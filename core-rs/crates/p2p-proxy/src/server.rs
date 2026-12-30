use super::{StreamBackend, parse_range};
use axum::{
    Router,
    body::{Body, Bytes},
    extract::State,
    http::{HeaderMap, Method, StatusCode, header},
    response::{IntoResponse, Response},
    routing::get,
};
use hyper::server::conn::http1;
use hyper_util::{
    rt::{TokioIo, TokioTimer},
    service::TowerToHyperService,
};
use std::{
    io,
    net::{Ipv4Addr, SocketAddr},
    sync::Arc,
    time::Duration,
};
use tokio::{
    io::AsyncReadExt,
    net::TcpListener,
    sync::Mutex,
    task::{JoinHandle, JoinSet},
    time::timeout,
};
use tokio_util::sync::CancellationToken;
use uuid::Uuid;

const IO_TIMEOUT: Duration = Duration::from_secs(30);
const CONNECTIONS: usize = 8;
struct Session {
    source: Arc<dyn StreamBackend>,
    current: Mutex<CancellationToken>,
    closed: CancellationToken,
    path: String,
}
pub struct Proxy {
    addr: SocketAddr,
    state: Arc<Session>,
    task: Option<JoinHandle<io::Result<()>>>,
}

impl Proxy {
    pub async fn start(source: Arc<dyn StreamBackend>) -> io::Result<Self> {
        let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).await?;
        let addr = listener.local_addr()?;
        let state = Arc::new(Session {
            source,
            current: Mutex::new(CancellationToken::new()),
            closed: CancellationToken::new(),
            path: format!("/play/{}", Uuid::new_v4().simple()),
        });
        let router = Router::new()
            .route(&state.path, get(serve))
            .with_state(state.clone());
        let closed = state.closed.clone();
        let task = tokio::spawn(async move {
            let mut active = JoinSet::new();
            loop {
                tokio::select! {
                    biased;
                    _=closed.cancelled()=>break,
                    Some(_)=active.join_next(),if !active.is_empty()=>{},
                    accepted=listener.accept()=>{
                        let (socket,_)=accepted?;
                        if active.len()>=CONNECTIONS {continue}
                        let svc=TowerToHyperService::new(router.clone());
                        active.spawn(async move{
                            let _=http1::Builder::new().keep_alive(false).max_buf_size(32768)
                                .timer(TokioTimer::new()).header_read_timeout(Duration::from_secs(5))
                                .serve_connection(TokioIo::new(socket),svc).await;
                        });
                    }
                }
            }
            drop(listener);
            active.shutdown().await;
            Ok(())
        });
        Ok(Self {
            addr,
            state,
            task: Some(task),
        })
    }

    /// Bearer capability, never include this URL in diagnostics.
    pub fn url(&self) -> String {
        format!("http://{}{}", self.addr, self.state.path)
    }
    pub async fn shutdown(mut self) -> io::Result<()> {
        self.state.closed.cancel();
        let result = if let Some(task) = self.task.take() {
            task.await.map_err(io::Error::other)?
        } else {
            Ok(())
        };
        self.state.source.shutdown().await;
        result
    }
}
impl Drop for Proxy {
    fn drop(&mut self) {
        self.state.closed.cancel();
    }
}

async fn serve(State(state): State<Arc<Session>>, method: Method, headers: HeaderMap) -> Response {
    let source = &state.source;
    let size = source.size();
    let mut builder = Response::builder()
        .header(header::ACCEPT_RANGES, "bytes")
        .header(header::CACHE_CONTROL, "no-store")
        .header(header::CONTENT_TYPE, source.mime());
    let span = if let Some(h) = headers.get(header::RANGE) {
        let Some(range) = h
            .to_str()
            .ok()
            .and_then(|v| parse_range(v, size))
            .filter(|_| headers.get_all(header::RANGE).iter().count() == 1)
        else {
            return finish(
                builder
                    .status(416)
                    .header(header::CONTENT_RANGE, format!("bytes */{size}"))
                    .header(header::CONTENT_LENGTH, 0),
                Body::empty(),
            );
        };
        builder = builder.status(206).header(
            header::CONTENT_RANGE,
            format!("bytes {}-{}/{size}", range.start, range.end - 1),
        );
        range
    } else {
        0..size
    };
    let mut left = span.end - span.start;
    builder = builder.header(header::CONTENT_LENGTH, left);
    if method == Method::HEAD || left == 0 {
        return finish(builder, Body::empty());
    }
    let token = state.closed.child_token();
    {
        let mut current = state.current.lock().await;
        current.cancel();
        *current = token.clone();
    }
    let mut reader = tokio::select! {
        biased;
        _=token.cancelled()=>return StatusCode::CONFLICT.into_response(),
        result=timeout(IO_TIMEOUT,source.open(span))=>match result{
            Ok(Ok(reader))=>reader,
            Ok(Err(_))=>return StatusCode::BAD_GATEWAY.into_response(),
            Err(_)=>return StatusCode::GATEWAY_TIMEOUT.into_response(),
        }
    };
    let stream = async_stream::try_stream! {
        while left>0{
            let mut buf=vec![0;left.min(65536) as usize];
            let n=tokio::select!{
                biased;
                _=token.cancelled()=>Err(io::Error::new(io::ErrorKind::Interrupted,"seek")),
                result=timeout(IO_TIMEOUT,reader.read(&mut buf))=>result.unwrap_or_else(|_|Err(io::ErrorKind::TimedOut.into())),
            }?;
            if n==0 {Err(io::Error::from(io::ErrorKind::UnexpectedEof))?}
            left-=n as u64;
            buf.truncate(n);
            yield Bytes::from(buf);
        }
    };
    // Annotate the error type for try_stream.
    let stream = futures_util::TryStreamExt::map_err(stream, |e: io::Error| e);
    finish(builder, Body::from_stream(stream))
}

fn finish(builder: axum::http::response::Builder, body: Body) -> Response {
    builder
        .body(body)
        .unwrap_or_else(|_| StatusCode::INTERNAL_SERVER_ERROR.into_response())
}
