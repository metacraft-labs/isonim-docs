## Bounded HTTP/1.1 request reading for the `isonim-docs` listeners: the
## `serve` static preview (`cli.nim`) and the live-reloading dev server
## (`dev_server.nim`, which `dev`, the self-documentation site and the design
## editor run).
##
## `std/asynchttpserver` reads a request's head and its whole body in one
## private step, before the handler runs. Its `maxBody` limit covers a
## `Content-Length` body only. A `Transfer-Encoding: chunked` body is read
## chunk by chunk with each chunk's size taken from the request as sent, and
## each read allocates that size up front, so a single request whose chunk
## size line says `7fffffffffff` makes the server allocate about 128 TiB and
## the process ends. No `asynchttpserver` setting changes that, and every Nim
## release this repository builds with reads chunked bodies the same way.
##
## Neither listener needs a chunked request body: the static preview takes no
## request body at all, and the dev server's save endpoints are posted by the
## browser, which sends a `Content-Length`. So `BoundedHttpServer` owns the
## accept loop and reads each request itself, with `asynchttpserver`'s
## interface (`listen`, `shouldAcceptRequest`, `acceptRequest`, `getPort`,
## `close`) and the same `asynchttpserver.Request` handed to the handler:
##
## * the request line must be `METHOD TARGET HTTP/d.d` (anything else is
##   `400`); each line is limited to `maxRequestLine` bytes, the head to
##   `maxHeaderLines` header lines and `maxHeadBytes` bytes in all (`431`
##   past either), and a header line needs a field name without whitespace
##   before its colon (`400`);
## * a request carrying `Transfer-Encoding` (chunked or any other coding) is
##   answered `411 Length Required` before any of its body is read, and the
##   connection is closed, since where that body ends is unknown;
## * a `Content-Length` body is read only when it is at most `maxBody` bytes
##   (`413` otherwise), and in slices as it arrives, so memory follows the
##   bytes actually received; a `Content-Length` that is not plain digits, or
##   is repeated, is `400`;
## * a connection whose reading or handler fails is closed on its own; the
##   listener goes on serving the others;
## * a `POST` without a body length is answered `411`, persistent
##   connections and the WebSocket upgrade hand-off behave as in
##   `asynchttpserver`, and `Expect: 100-continue` is answered just before a
##   body is read.

when defined(js):
  {.error: "bounded_http.nim is a C-target server module; it has no meaning on the JS target".}

import std/[asyncdispatch, asyncnet, asynchttpserver, httpcore, parseutils,
            strutils, uri]
from std/nativesockets import Domain, AF_INET
import chronicles

const
  maxRequestLine* = 8 * 1024
    ## Longest request line or header line, in bytes (`asynchttpserver`'s).
  maxHeaderLines* = 100
    ## Most header lines in one request head.
  maxHeadBytes* = 64 * 1024
    ## Most bytes in one request head: the request line and every header
    ## line together.
  defaultMaxRequestBody* = 8 * 1024 * 1024
    ## Largest `Content-Length` body, in bytes (`asynchttpserver`'s default
    ## `maxBody`).
  bodySlice = 64 * 1024
    ## Most body bytes read (and so allocated) ahead of what has arrived.
  descriptorsFallback = 16_000
    ## File-descriptor budget when the OS limit cannot be read (as
    ## `asynchttpserver`'s `nimMaxDescriptorsFallback`).

type
  BoundedHttpServer* = ref object
    ## An HTTP/1.1 listener with `asynchttpserver`'s interface whose request
    ## reading is bounded (see the module documentation).
    socket: AsyncSocket
    maxBody: int
    maxFDs: int

  RequestHandler* = proc (request: Request): Future[void] {.closure, gcsafe.}

proc newBoundedHttpServer*(maxBody = defaultMaxRequestBody): BoundedHttpServer =
  ## A listener that reads `Content-Length` bodies of at most `maxBody` bytes
  ## (`0`: no request body at all) and refuses every request that carries
  ## `Transfer-Encoding`.
  BoundedHttpServer(maxBody: maxBody, maxFDs: descriptorsFallback)

proc listen*(server: BoundedHttpServer; port: Port; address = "";
             domain = AF_INET) =
  ## Binds `address:port` (every interface when `address` is "") and starts
  ## listening. The socket is closed again when binding fails.
  when declared(maxDescriptors):
    server.maxFDs =
      try: maxDescriptors()
      except CatchableError: descriptorsFallback
  let socket = newAsyncSocket(domain)
  try:
    socket.setSockOpt(OptReuseAddr, true)
    socket.bindAddr(port, address)
    socket.listen()
  except CatchableError:
    socket.close()
    raise
  server.socket = socket

proc getPort*(server: BoundedHttpServer): Port =
  ## The port the listener is bound to (the OS's pick after `Port(0)`).
  server.socket.getLocalAddr()[1]

proc close*(server: BoundedHttpServer) =
  ## Stops listening. Connections already accepted run to their end.
  server.socket.close()

proc shouldAcceptRequest*(server: BoundedHttpServer;
                          assumedDescriptorsPerRequest = 5): bool {.inline.} =
  ## As `asynchttpserver.shouldAcceptRequest`: false while accepting one more
  ## connection could run the process out of file descriptors.
  assumedDescriptorsPerRequest < 0 or
    activeDescriptors() + assumedDescriptorsPerRequest < server.maxFDs

proc statusMessage(code: HttpCode; text: string; close: bool): string =
  ## A complete plain-text response, optionally announcing the close.
  result = "HTTP/1.1 " & $code & "\c\L" &
    "Content-Type: text/plain; charset=utf-8\c\L" &
    "Content-Length: " & $text.len & "\c\L"
  if close:
    result.add "Connection: close\c\L"
  result.add "\c\L"
  result.add text

proc refuse(client: AsyncSocket; code: HttpCode; text: string) {.async.} =
  ## Answers `code` and closes the connection: once a request head is
  ## refused, the bytes after it cannot be read as the next request.
  await client.send(statusMessage(code, text, close = true))
  client.close()

proc parseRequestLine(line: string; request: var Request): bool =
  ## Fills the method, target and protocol of `request` from
  ## `METHOD TARGET HTTP/d.d`; false when `line` is not of that form.
  let parts = line.split(' ')
  if parts.len != 3:
    return false
  case parts[0]
  of "GET": request.reqMethod = HttpGet
  of "POST": request.reqMethod = HttpPost
  of "HEAD": request.reqMethod = HttpHead
  of "PUT": request.reqMethod = HttpPut
  of "DELETE": request.reqMethod = HttpDelete
  of "PATCH": request.reqMethod = HttpPatch
  of "OPTIONS": request.reqMethod = HttpOptions
  of "CONNECT": request.reqMethod = HttpConnect
  of "TRACE": request.reqMethod = HttpTrace
  else: return false
  if parts[1].len == 0:
    return false
  try:
    parseUri(parts[1], request.url)
  except ValueError:
    return false
  # RFC 9112 section 2.3: HTTP-version = "HTTP/" DIGIT "." DIGIT.
  let version = parts[2]
  if version.len != 8 or not version.startsWith("HTTP/") or
      version[5] notin Digits or version[6] != '.' or version[7] notin Digits:
    return false
  request.protocol = (orig: version, major: ord(version[5]) - ord('0'),
                      minor: ord(version[7]) - ord('0'))
  true

proc readBody(client: AsyncSocket; length: int): Future[string] {.async.} =
  ## Reads `length` body bytes, `bodySlice` at a time, so no more than one
  ## slice is allocated ahead of what has arrived. Shorter when the peer
  ## closes first.
  result = ""
  while result.len < length:
    let part = await client.recv(min(bodySlice, length - result.len))
    if part.len == 0:
      break
    result.add part

proc processClient(server: BoundedHttpServer; client: AsyncSocket;
                   address: string; callback: RequestHandler) {.async.} =
  ## Reads and serves the requests of one connection until it closes.
  while not client.isClosed:
    var request = Request(client: client, hostname: address,
                          headers: newHttpHeaders(), url: initUri())

    # The request line, after at most one empty line (RFC 9112 section 2.2).
    var line = ""
    for _ in 0 .. 1:
      line = await client.recvLine(maxLength = maxRequestLine)
      if line.len == 0:                    # the peer closed the connection
        client.close()
        return
      if line != "\c\L":
        break
    if line.len > maxRequestLine:
      await client.refuse(Http413, "Request line too long.")
      return
    if not parseRequestLine(line, request):
      await client.refuse(Http400, "Malformed request line.")
      return

    # The header fields, up to the empty line that ends the head.
    var headBytes = line.len
    var headerLines = 0
    var contentLengthFields = 0
    while true:
      line = await client.recvLine(maxLength = maxRequestLine)
      if line.len == 0:
        client.close()
        return
      if line == "\c\L":
        break
      inc headerLines
      headBytes += line.len
      if line.len > maxRequestLine or headerLines > maxHeaderLines or
          headBytes > maxHeadBytes:
        await client.refuse(Http431, "Request header fields too large.")
        return
      let (key, value) = parseHeader(line)
      # RFC 9112 section 5.1: no whitespace in or after a field name, and a
      # line without a colon is not a field.
      if key.len == 0 or key.len >= line.len or key.contains(Whitespace):
        await client.refuse(Http400, "Malformed header field.")
        return
      if cmpIgnoreCase(key, "Content-Length") == 0:
        inc contentLengthFields
      request.headers[key] = value

    # The body. Nothing after the head has been read yet: a transfer coding
    # is refused here, so no chunk size taken from the request is ever used.
    if request.headers.hasKey("Transfer-Encoding"):
      await client.refuse(Http411,
        "Transfer-Encoding is not accepted; send the body with a Content-Length.")
      return
    var contentLength = 0
    if request.headers.hasKey("Content-Length"):
      let values = seq[string](request.headers["Content-Length"])
      if contentLengthFields != 1 or values.len != 1 or values[0].len == 0 or
          not values[0].allCharsInSet(Digits):
        await client.refuse(Http400, "Invalid Content-Length.")
        return
      discard parseSaturatedNatural(values[0], contentLength)
      if contentLength > server.maxBody:
        await client.refuse(Http413, "Request body too large.")
        return
    elif request.reqMethod == HttpPost:
      # As `asynchttpserver`: a POST has to state how long its body is.
      await client.send(statusMessage(Http411, "Content-Length required.",
                                      close = false))
      continue
    if contentLength > 0:
      if "100-continue" in request.headers.getOrDefault("Expect"):
        await client.send("HTTP/1.1 100 Continue\c\L\c\L")
      request.body = await client.readBody(contentLength)
      if request.body.len != contentLength:  # the peer closed mid-body
        client.close()
        return

    await callback(request)

    # After a WebSocket upgrade the handler owned the socket until it ended.
    let connection = request.headers.getOrDefault("Connection")
    if "upgrade" in connection:
      client.close()
      return
    # Persistent connections: HTTP/1.1 unless `Connection: close`, HTTP/1.0
    # only with `Connection: keep-alive`.
    let keepAlive =
      (request.protocol == HttpVer11 and
        cmpIgnoreCase(connection, "close") != 0) or
      (request.protocol == HttpVer10 and
        cmpIgnoreCase(connection, "keep-alive") == 0)
    if not keepAlive:
      client.close()
      return

proc serveClient(server: BoundedHttpServer; client: AsyncSocket;
                 address: string; callback: RequestHandler) {.async.} =
  ## `processClient`, with a failure (a socket error, a raising handler)
  ## closing this connection instead of reaching the event loop.
  try:
    await processClient(server, client, address, callback)
  except CatchableError as e:
    warn "http_connection_failed", peer = address, err = e.msg
    if not client.isClosed:
      client.close()

proc acceptRequest*(server: BoundedHttpServer;
                    callback: RequestHandler) {.async.} =
  ## Accepts one connection and serves its requests with `callback` in the
  ## background. Loop around it, as around `asynchttpserver.acceptRequest`.
  let (address, client) = await server.socket.acceptAddr()
  asyncCheck serveClient(server, client, address, callback)
