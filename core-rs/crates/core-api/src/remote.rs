//! Opt-in LAN Remote / Companion API server (Stage 5).
//! Completely isolated from the loopback `127.0.0.1` Range proxy.
//! Disabled by default; requires an explicit 6-digit PIN header (`X-Zonan-Pin`).
#![forbid(unsafe_code)]

use anyhow::Result;
use serde_json::{Value, json};
use std::{
    collections::VecDeque,
    net::{IpAddr, Ipv4Addr, SocketAddr},
    sync::{Arc, Mutex},
    time::Duration,
};
use tokio::{
    io::{AsyncReadExt, AsyncWriteExt},
    net::{TcpListener, TcpStream},
    sync::oneshot,
    task::JoinHandle,
    time::timeout,
};

const MAX_QUEUE: usize = 64;
const MAX_REQ_BYTES: usize = 8 * 1024;

struct RemoteState {
    pin: String,
    queue: Mutex<VecDeque<Value>>,
    snapshot: Mutex<Value>,
}

pub struct RemoteServer {
    addr: SocketAddr,
    state: Arc<RemoteState>,
    shutdown_tx: Option<oneshot::Sender<()>>,
    task: Option<JoinHandle<()>>,
}

impl RemoteServer {
    pub async fn start(bind_ip: Option<IpAddr>, pin: String) -> Result<Self> {
        anyhow::ensure!(
            pin.len() == 6 && pin.bytes().all(|b| b.is_ascii_digit()),
            "remote PIN must be exactly 6 digits"
        );
        let ip = bind_ip.unwrap_or(IpAddr::V4(Ipv4Addr::LOCALHOST));
        let listener = TcpListener::bind((ip, 0)).await?;
        let addr = listener.local_addr()?;
        let state = Arc::new(RemoteState {
            pin,
            queue: Mutex::new(VecDeque::new()),
            snapshot: Mutex::new(json!({ "playing": false, "title": "" })),
        });
        let (shutdown_tx, mut shutdown_rx) = oneshot::channel::<()>();
        let accept_state = state.clone();
        let task = tokio::spawn(async move {
            loop {
                tokio::select! {
                    biased;
                    _ = &mut shutdown_rx => break,
                    accepted = listener.accept() => {
                        let Ok((socket, _)) = accepted else { break };
                        let st = accept_state.clone();
                        tokio::spawn(async move {
                            let _ = handle_http(socket, st).await;
                        });
                    }
                }
            }
        });
        Ok(Self {
            addr,
            state,
            shutdown_tx: Some(shutdown_tx),
            task: Some(task),
        })
    }

    pub fn addr(&self) -> SocketAddr {
        self.addr
    }

    pub fn pin(&self) -> &str {
        &self.state.pin
    }

    pub fn set_snapshot(&self, value: Value) {
        if let Ok(mut snap) = self.state.snapshot.lock() {
            *snap = value;
        }
    }

    pub fn drain_commands(&self) -> Vec<Value> {
        self.state
            .queue
            .lock()
            .map(|mut q| q.drain(..).collect())
            .unwrap_or_default()
    }

    pub async fn shutdown(mut self) {
        if let Some(tx) = self.shutdown_tx.take() {
            let _ = tx.send(());
        }
        if let Some(task) = self.task.take() {
            let _ = task.await;
        }
    }
}

impl Drop for RemoteServer {
    fn drop(&mut self) {
        if let Some(tx) = self.shutdown_tx.take() {
            let _ = tx.send(());
        }
    }
}

fn constant_time_eq(a: &str, b: &str) -> bool {
    let ab = a.as_bytes();
    let bb = b.as_bytes();
    if ab.len() != bb.len() {
        return false;
    }
    let mut diff = 0u8;
    for (x, y) in ab.iter().zip(bb.iter()) {
        diff |= x ^ y;
    }
    diff == 0
}

async fn handle_http(mut stream: TcpStream, state: Arc<RemoteState>) -> Result<()> {
    let mut buf = vec![0u8; MAX_REQ_BYTES];
    let n = timeout(Duration::from_secs(5), stream.read(&mut buf)).await??;
    if n == 0 {
        return Ok(());
    }
    let raw = String::from_utf8_lossy(&buf[..n]);
    let (head, body) = raw.split_once("\r\n\r\n").unwrap_or((raw.as_ref(), ""));
    let mut lines = head.lines();
    let first = lines.next().unwrap_or_default();
    let mut parts = first.split_whitespace();
    let method = parts.next().unwrap_or_default();
    let path = parts.next().unwrap_or_default();

    let supplied_pin = lines.find_map(|line| {
        let (k, v) = line.split_once(':')?;
        if k.trim().eq_ignore_ascii_case("x-zonan-pin") {
            Some(v.trim())
        } else {
            None
        }
    });
    if !supplied_pin.is_some_and(|p| constant_time_eq(p, &state.pin)) {
        write_json(
            &mut stream,
            "403 Forbidden",
            &json!({ "error": "invalid pin" }),
        )
        .await?;
        return Ok(());
    }

    match (method, path) {
        ("GET", "/status") => {
            let snap = state
                .snapshot
                .lock()
                .map(|s| s.clone())
                .unwrap_or_else(|_| json!({}));
            write_json(&mut stream, "200 OK", &snap).await?;
        }
        ("POST", "/command") => {
            let Ok(cmd) = serde_json::from_str::<Value>(body) else {
                write_json(
                    &mut stream,
                    "400 Bad Request",
                    &json!({ "error": "bad json" }),
                )
                .await?;
                return Ok(());
            };
            let action = cmd["action"].as_str().unwrap_or_default();
            if !matches!(
                action,
                "play_pause" | "seek_rel" | "volume" | "mute" | "next" | "prev" | "stop"
            ) {
                write_json(
                    &mut stream,
                    "400 Bad Request",
                    &json!({ "error": "unknown action" }),
                )
                .await?;
                return Ok(());
            }
            if let Ok(mut q) = state.queue.lock() {
                if q.len() >= MAX_QUEUE {
                    q.pop_front();
                }
                q.push_back(cmd);
            }
            write_json(&mut stream, "200 OK", &json!({ "queued": true })).await?;
        }
        _ => {
            write_json(
                &mut stream,
                "404 Not Found",
                &json!({ "error": "not found" }),
            )
            .await?;
        }
    }
    Ok(())
}

async fn write_json(stream: &mut TcpStream, status: &str, body: &Value) -> Result<()> {
    let payload = serde_json::to_string(body)?;
    let resp = format!(
        "HTTP/1.1 {status}\r\n\
         Content-Type: application/json\r\n\
         Cache-Control: no-store\r\n\
         Content-Length: {}\r\n\
         Connection: close\r\n\r\n{payload}",
        payload.len()
    );
    stream.write_all(resp.as_bytes()).await?;
    stream.flush().await?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[tokio::test]
    async fn remote_requires_pin_and_queues_commands() -> Result<()> {
        let server = RemoteServer::start(None, "654321".into()).await?;
        let addr = server.addr();

        // Missing PIN rejected.
        let mut s = TcpStream::connect(addr).await?;
        s.write_all(b"GET /status HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n")
            .await?;
        let mut buf = vec![0u8; 512];
        let n = s.read(&mut buf).await?;
        assert!(String::from_utf8_lossy(&buf[..n]).contains("403 Forbidden"));

        // Valid command queued.
        let body = r#"{"action":"play_pause"}"#;
        let req = format!(
            "POST /command HTTP/1.1\r\nHost: 127.0.0.1\r\nX-Zonan-Pin: 654321\r\nContent-Length: {}\r\n\r\n{body}",
            body.len()
        );
        let mut s2 = TcpStream::connect(addr).await?;
        s2.write_all(req.as_bytes()).await?;
        let n = s2.read(&mut buf).await?;
        assert!(String::from_utf8_lossy(&buf[..n]).contains("200 OK"));
        let cmds = server.drain_commands();
        assert_eq!(cmds.len(), 1);
        assert_eq!(cmds[0]["action"], "play_pause");

        server.shutdown().await;
        Ok(())
    }
}
