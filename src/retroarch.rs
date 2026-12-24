use anyhow::{anyhow, Context, Result};
use std::net::{ToSocketAddrs, UdpSocket};
use std::time::Duration;

/// Cliente para a Network Control Interface oficial do RetroArch (UDP).
pub struct RetroArchClient {
    socket: UdpSocket,
    endpoint: String,
}

impl RetroArchClient {
    pub fn connect(host: &str, port: u16) -> Result<Self> {
        let endpoint = format!("{host}:{port}");
        let remote = endpoint
            .to_socket_addrs()
            .with_context(|| format!("Endereço inválido: {endpoint}"))?
            .next()
            .ok_or_else(|| anyhow!("Não foi possível resolver {endpoint}"))?;

        let bind_address = if remote.is_ipv6() { "[::]:0" } else { "0.0.0.0:0" };
        let socket = UdpSocket::bind(bind_address)?;
        socket.connect(remote)?;
        socket.set_read_timeout(Some(Duration::from_millis(700)))?;
        socket.set_write_timeout(Some(Duration::from_millis(700)))?;

        Ok(Self { socket, endpoint })
    }

    pub fn endpoint(&self) -> &str {
        &self.endpoint
    }

    pub fn send(&self, command: &str) -> Result<()> {
        self.socket
            .send(command.as_bytes())
            .with_context(|| format!("Falha ao enviar comando {command}"))?;
        Ok(())
    }

    pub fn request(&self, command: &str) -> Result<String> {
        let mut stale = [0_u8; 2048];
        let _ = self.socket.set_read_timeout(Some(Duration::from_millis(1)));
        while self.socket.recv(&mut stale).is_ok() {}
        self.socket.set_read_timeout(Some(Duration::from_millis(700)))?;

        self.send(command)?;
        let mut buffer = [0_u8; 8192];
        let size = self
            .socket
            .recv(&mut buffer)
            .with_context(|| format!("Sem resposta para {command}. Confira network_cmd_enable e a porta."))?;
        Ok(String::from_utf8_lossy(&buffer[..size]).trim().to_string())
    }

    pub fn status(&self) -> Result<String> {
        self.request("GET_STATUS")
    }

    pub fn read_memory(&self, address: u32, size: usize) -> Result<String> {
        self.request(&format!("READ_CORE_MEMORY {address:X} {}", size.clamp(1, 4096)))
    }
}
