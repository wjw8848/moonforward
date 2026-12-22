///|
pub suberror EndpointError {
  InvalidEndpoint(String)
}

///|
priv enum Endpoint {
  Numeric(@socket.Addr)
  Named(String, Int32)
}

///|
fn Endpoint::parse(address : String) -> Endpoint raise EndpointError {
  if address.has_prefix("[") {
    let addr = @socket.Addr::parse(address) catch {
      _ => raise InvalidEndpoint(address)
    }
    if addr.port() == 0 {
      raise InvalidEndpoint(address)
    }
    return Numeric(addr)
  }
  guard address.split_once(":") is Some((host, port_text)) else {
    raise InvalidEndpoint(address)
  }
  if host.is_empty() || host.length() > 254 || port_text.length() > 5 {
    raise InvalidEndpoint(address)
  }
  for c in port_text {
    if c < '0' || c > '9' {
      raise InvalidEndpoint(address)
    }
  }
  let port = @string.parse_int(port_text) catch {
    _ => raise InvalidEndpoint(address)
  }
  if port < 1 || port > 65535 {
    raise InvalidEndpoint(address)
  }
  let mut numeric = true
  for c in host {
    if c is ('0'..<='9') || c == '.' {
      continue
    }
    if !(c is ('a'..<='z') || c is ('A'..<='Z') || c == '-' || c == '_') {
      raise InvalidEndpoint(address)
    }
    numeric = false
  }
  if numeric {
    let addr = @socket.Addr::parse(address) catch {
      _ => raise InvalidEndpoint(address)
    }
    return Numeric(addr)
  }
  let name = host.to_owned()
  if name.has_prefix(".") || name.contains("..") {
    raise InvalidEndpoint(address)
  }
  Named(name, port)
}

///|
async fn Endpoint::connect(self : Endpoint) -> @socket.Tcp {
  match self {
    Numeric(addr) => @socket.Tcp::connect(addr)
    Named(host, port) => @socket.Tcp::connect_to_host(host, port~)
  }
}
