//! Optional Watch Party WebSocket server (stage 5).
//! Disabled by default; started only by explicit user action with a room PIN.
#![forbid(unsafe_code)]

mod ws;

use anyhow::Result;
use serde::{Deserialize, Serialize};
use std::{
    net::{IpAddr, Ipv4Addr, SocketAddr},
    sync::{Arc, Mutex},
    time::Duration,
};
use tokio::{
    io::{AsyncReadExt, AsyncWriteExt},
    net::{TcpListener, TcpStream},
    sync::broadcast,
    task::JoinHandle,
    time::timeout,
};
use uuid::Uuid;
use ws::{WsFrame, accept_key, read_frame, write_frame};

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(tag = "type", rename_all = "snake_case")]
pub enum PartyEvent {
    Play { position_ms: i64 },
    Pause { position_ms: i64 },
    Seek { position_ms: i64 },
    Rate { rate: f64 },
    Chat { sender: String, text: String },
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct PartyStatus {
    pub active: bool,
    pub room_id: String,
    pub addr: String,
    pub pin: String,
    pub clients: usize,
}

struct SharedState {
    pin: String,
    tx: broadcast::Sender<String>,
    clients: Mutex<usize>,
}

pub struct WatchPartyServer {
    room_id: String,
    addr: SocketAddr,
    state: Arc<SharedState>,
    shutdown_tx: Option<tokio::sync::oneshot::Sender<()>>,
    task: Option<JoinHandle<()>>,
}

impl WatchPartyServer {
    pub async fn start(bind_ip: Option<IpAddr>, pin: String) -> Result<Self> {
        anyhow::ensure!(
            pin.len() >= 4 && pin.len() <= 32,
            "watch-party PIN must be 4..32 characters"
        );
        let ip = bind_ip.unwrap_or(IpAddr::V4(Ipv4Addr::LOCALHOST));
        let listener = TcpListener::bind((ip, 0)).await?;
        let addr = listener.local_addr()?;
        let room_id = Uuid::new_v4().simple().to_string();
        let (tx, _) = broadcast::channel::<String>(64);
        let state = Arc::new(SharedState {
            pin,
            tx,
            clients: Mutex::new(0),
        });
        let (shutdown_tx, mut shutdown_rx) = tokio::sync::oneshot::channel::<()>();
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
                            let _ = handle_client(socket, st).await;
                        });
                    }
                }
            }
        });
        Ok(Self {
            room_id,
            addr,
            state,
            shutdown_tx: Some(shutdown_tx),
            task: Some(task),
        })
    }

    pub fn status(&self) -> PartyStatus {
        let clients = self.state.clients.lock().map(|c| *c).unwrap_or(0);
        PartyStatus {
            active: true,
            room_id: self.room_id.clone(),
            addr: format!("ws://{}/party?pin={}", self.addr, self.state.pin),
            pin: self.state.pin.clone(),
            clients,
        }
    }

    pub fn addr(&self) -> SocketAddr {
        self.addr
    }

    pub fn broadcast(&self, event: &PartyEvent) -> Result<usize> {
        let json = serde_json::to_string(event)?;
        Ok(self.state.tx.send(json).unwrap_or(0))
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

impl Drop for WatchPartyServer {
    fn drop(&mut self) {
        if let Some(tx) = self.shutdown_tx.take() {
            let _ = tx.send(());
        }
    }
}

async fn handle_client(mut stream: TcpStream, state: Arc<SharedState>) -> Result<()> {
    let mut buf = vec![0u8; 4096];
    let n = timeout(Duration::from_secs(5), stream.read(&mut buf)).await??;
    let req = String::from_utf8_lossy(&buf[..n]);
    let mut lines = req.lines();
    let request_line = lines.next().unwrap_or_default();
    let path = request_line.split_whitespace().nth(1).unwrap_or_default();
    let pin_ok = path
        .split_once("pin=")
        .map(|(_, rest)| rest.split('&').next().unwrap_or_default())
        .is_some_and(|p| p == state.pin);
    if !pin_ok {
        stream
            .write_all(b"HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\n\r\n")
            .await?;
        return Ok(());
    }

    let ws_key = lines.find_map(|line| {
        let (k, v) = line.split_once(':')?;
        if k.trim().eq_ignore_ascii_case("sec-websocket-key") {
            Some(v.trim().to_owned())
        } else {
            None
        }
    });
    let Some(key) = ws_key else {
        stream
            .write_all(b"HTTP/1.1 400 Bad Request\r\nContent-Length: 0\r\n\r\n")
            .await?;
        return Ok(());
    };

    let accept = accept_key(&key);
    let handshake = format!(
        "HTTP/1.1 101 Switching Protocols\r\n\
         Upgrade: websocket\r\n\
         Connection: Upgrade\r\n\
         Sec-WebSocket-Accept: {accept}\r\n\r\n"
    );
    stream.write_all(handshake.as_bytes()).await?;
    stream.flush().await?;

    if let Ok(mut c) = state.clients.lock() {
        *c += 1;
    }
    let mut rx = state.tx.subscribe();
    let (mut reader, mut writer) = stream.into_split();

    loop {
        tokio::select! {
            incoming = read_frame(&mut reader) => {
                match incoming? {
                    Some(WsFrame::Text(text)) => {
                        if let Ok(event) = serde_json::from_str::<PartyEvent>(&text)
                            && let Ok(normalized) = serde_json::to_string(&event)
                        {
                            let _ = state.tx.send(normalized);
                        }
                    }
                    Some(WsFrame::Ping(payload)) => {
                        let _ = write_frame(&mut writer, 0xA, &payload).await;
                    }
                    Some(WsFrame::Close) | None => break,
                }
            }
            msg = rx.recv() => {
                match msg {
                    Ok(json) => {
                        if write_frame(&mut writer, 0x1, json.as_bytes()).await.is_err() {
                            break;
                        }
                    }
                    Err(broadcast::error::RecvError::Lagged(_)) => continue,
                    Err(broadcast::error::RecvError::Closed) => break,
                }
            }
        }
    }

    if let Ok(mut c) = state.clients.lock() {
        *c = c.saturating_sub(1);
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[tokio::test]
    async fn party_rejects_wrong_pin_and_accepts_valid_ws() -> Result<()> {
        let server = WatchPartyServer::start(None, "123456".into()).await?;
        let addr = server.addr();

        // Wrong PIN rejected with 403.
        let mut bad = TcpStream::connect(addr).await?;
        bad.write_all(
            b"GET /party?pin=000000 HTTP/1.1\r\nHost: 127.0.0.1\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\n\r\n",
        )
        .await?;
        let mut resp = [0u8; 64];
        let n = bad.read(&mut resp).await?;
        assert!(String::from_utf8_lossy(&resp[..n]).starts_with("HTTP/1.1 403"));

        // Valid PIN upgrades and receives broadcast.
        let mut ok = TcpStream::connect(addr).await?;
        ok.write_all(
            b"GET /party?pin=123456 HTTP/1.1\r\nHost: 127.0.0.1\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\n\r\n",
        )
        .await?;
        let mut hdr = vec![0u8; 256];
        let n = ok.read(&mut hdr).await?;
        let text = String::from_utf8_lossy(&hdr[..n]);
        assert!(text.contains("101 Switching Protocols"));
        assert!(text.contains("s3pPLMBiTxaQ9kYGzzhZRbK+xOo="));

        tokio::time::sleep(Duration::from_millis(20)).await;
        server.broadcast(&PartyEvent::Seek { position_ms: 42000 })?;
        let frame = timeout(Duration::from_secs(2), read_frame(&mut ok)).await??;
        match frame {
            Some(WsFrame::Text(msg)) => {
                let parsed: PartyEvent = serde_json::from_str(&msg)?;
                assert_eq!(parsed, PartyEvent::Seek { position_ms: 42000 });
            }
            _ => anyhow::bail!("expected text frame"),
        }
        server.shutdown().await;
        Ok(())
    }
}
