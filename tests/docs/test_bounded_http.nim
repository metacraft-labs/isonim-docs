## `bounded_http` -- the request reader both `isonim-docs` listeners use --
## over a real loopback socket, in process. C-target only.
##
## `test_request_body_bounds.nim` runs the two listeners as child processes;
## this suite pins the reader's own contract with a small body limit:
##
##   * a `Content-Length` body reaches the handler byte for byte, also when
##     it arrives in several slices and at the dev server's save endpoint,
##     and a persistent connection carries several requests;
##   * `Expect: 100-continue` is answered before the body is read;
##   * a request carrying `Transfer-Encoding` is answered `411` without the
##     handler running and the connection is closed;
##   * a body over the limit is `413`; a `Content-Length` that is not plain
##     digits, or is repeated, is `400`; a `POST` without a length is `411`
##     with the connection kept;
##   * a malformed request line or HTTP version, or a malformed header field,
##     is `400`; an over-long line or a head with too many lines or bytes is
##     `431`;
##   * a handler that raises closes only its own connection.
##
## Every read has a deadline, so a reader that stops answering fails the
## test instead of hanging it.

when defined(js):
  {.error: "test_bounded_http is a C-target-only suite (bounded_http is a server module)".}

import std/[unittest, asyncdispatch, asyncnet, asynchttpserver, strutils]
import ../../src/bounded_http
import ../../src/dev_server
import ./helpers/fixture_dir

type Response = tuple[status: string, headers: seq[string], body: string]

const ioTimeoutMs = 5_000

var handled = 0  ## requests that reached the handler

proc echoHandler(req: Request) {.async, gcsafe.} =
  {.cast(gcsafe).}:
    inc handled
  if req.url.path == "/raise":
    raise newException(ValueError, "handler failure")
  await req.respond(Http200, req.body)

proc startServer(handler: RequestHandler; maxBody = 64): BoundedHttpServer =
  ## A listener on an OS-assigned loopback port, serving in the background.
  result = newBoundedHttpServer(maxBody = maxBody)
  result.listen(Port(0), "127.0.0.1")
  let server = result
  proc acceptLoop() {.async.} =
    while true:
      try:
        await server.acceptRequest(handler)
      except OSError:
        break  # the test closed the listener
  asyncCheck acceptLoop()

proc within[T](fut: Future[T]): T =
  ## `fut`'s value, or an error when it is not there within `ioTimeoutMs`.
  if not waitFor fut.withTimeout(ioTimeoutMs):
    raise newException(IOError, "no answer within " & $ioTimeoutMs & " ms")
  fut.read

proc connectTo(server: BoundedHttpServer): AsyncSocket =
  result = newAsyncSocket()
  waitFor result.connect("127.0.0.1", server.getPort())

proc readResponse(s: AsyncSocket): Future[Response] {.async.} =
  ## Status code, header lines and `Content-Length` body of one response
  ## ("" status when the connection closed first).
  let statusLine = await s.recvLine()
  if not statusLine.startsWith("HTTP/1.1 ") or statusLine.len < 12:
    return
  result.status = statusLine[9 .. 11]
  var length = 0
  while true:
    let line = await s.recvLine()
    if line.len == 0 or line == "\c\L":
      break
    result.headers.add line
    if line.toLowerAscii.startsWith("content-length:"):
      length = parseInt(line[len("content-length:") .. ^1].strip)
  if length > 0:
    result.body = await s.recv(length)

proc exchange(s: AsyncSocket; request: string): Response =
  waitFor s.send(request)
  within s.readResponse()

proc closedByPeer(s: AsyncSocket): bool =
  ## True when the peer has closed the connection (nothing more to read).
  (within s.recv(1)).len == 0

proc refused(server: BoundedHttpServer; request: string): Response =
  ## Sends `request` on a new connection; the answer, after checking that
  ## the handler did not run and the server closed the connection.
  let before = handled
  let s = server.connectTo()
  result = s.exchange(request)
  check handled == before
  check s.closedByPeer()
  s.close()

proc stillServes(server: BoundedHttpServer): bool =
  let s = server.connectTo()
  result = s.exchange("GET / HTTP/1.1\c\LHost: t\c\L\c\L").status == "200"
  s.close()

suite "bounded_http -- bounded request reading over a real socket (C-target)":

  test "a Content-Length body reaches the handler byte for byte":
    let server = startServer(echoHandler)
    let s = server.connectTo()
    let r = s.exchange("POST /echo HTTP/1.1\c\LHost: t\c\L" &
                       "Content-Length: 11\c\L\c\Lhello world")
    check r.status == "200"
    check r.body == "hello world"
    s.close()
    server.close()

  test "a body larger than one read slice arrives whole":
    let server = startServer(echoHandler, maxBody = 512 * 1024)
    let body = block:
      var b = newStringOfCap(300_000)
      for i in 0 ..< 300_000: b.add char(ord('a') + i mod 26)
      b
    let s = server.connectTo()
    let r = s.exchange("POST /echo HTTP/1.1\c\LHost: t\c\L" &
                       "Content-Length: " & $body.len & "\c\L\c\L" & body)
    check r.status == "200"
    check r.body == body
    s.close()
    server.close()

  test "a persistent connection carries several requests":
    let server = startServer(echoHandler)
    let s = server.connectTo()
    check s.exchange("GET /a HTTP/1.1\c\LHost: t\c\L\c\L").status == "200"
    let r = s.exchange("POST /b HTTP/1.1\c\LHost: t\c\LContent-Length: 2\c\L\c\Lok")
    check r.status == "200"
    check r.body == "ok"
    check s.exchange("GET /c HTTP/1.1\c\LHost: t\c\L\c\L").status == "200"
    s.close()
    server.close()

  test "Expect: 100-continue is answered before the body is read":
    let server = startServer(echoHandler)
    let s = server.connectTo()
    let interim = s.exchange("POST /echo HTTP/1.1\c\LHost: t\c\L" &
      "Expect: 100-continue\c\LContent-Length: 5\c\L\c\L")
    check interim.status == "100"
    let r = s.exchange("abcde")
    check r.status == "200"
    check r.body == "abcde"
    s.close()
    server.close()

  test "Transfer-Encoding is answered 411 without running the handler":
    let server = startServer(echoHandler)
    for request in [
        "POST /echo HTTP/1.1\c\LHost: t\c\LTransfer-Encoding: chunked\c\L\c\L" &
          "7fffffffffff\c\L",
        "GET / HTTP/1.1\c\LHost: t\c\LTransfer-Encoding: chunked\c\L\c\L0\c\L\c\L",
        "PUT /x HTTP/1.1\c\LHost: t\c\Ltransfer-encoding: gzip, chunked\c\L" &
          "Content-Length: 3\c\L\c\Labc"]:
      let r = server.refused(request)
      check r.status == "411"
      check "Connection: close" in r.headers
      check "Transfer-Encoding" in r.body
    check server.stillServes()
    server.close()

  test "a body over the limit is 413 and one at the limit is read":
    let server = startServer(echoHandler, maxBody = 64)
    check server.refused("POST /echo HTTP/1.1\c\LHost: t\c\L" &
                         "Content-Length: 65\c\L\c\L").status == "413"
    check server.refused("POST /echo HTTP/1.1\c\LHost: t\c\L" &
      "Content-Length: 99999999999999999999999\c\L\c\L").status == "413"
    let s = server.connectTo()
    let r = s.exchange("POST /echo HTTP/1.1\c\LHost: t\c\L" &
                       "Content-Length: 64\c\L\c\L" & 'x'.repeat(64))
    check r.status == "200"
    check r.body == 'x'.repeat(64)
    s.close()
    server.close()

  test "with maxBody = 0 any body is 413 and a bodiless request is served":
    let server = startServer(echoHandler, maxBody = 0)
    check server.refused("POST /echo HTTP/1.1\c\LHost: t\c\L" &
                         "Content-Length: 1\c\L\c\Lx").status == "413"
    let s = server.connectTo()
    check s.exchange("POST /echo HTTP/1.1\c\LHost: t\c\L" &
                     "Content-Length: 0\c\L\c\L").status == "200"
    s.close()
    check server.stillServes()
    server.close()

  test "a Content-Length that is not plain digits, or is repeated, is 400":
    let server = startServer(echoHandler)
    for lengthFields in ["Content-Length: abc\c\L", "Content-Length: -1\c\L",
                         "Content-Length: +3\c\L", "Content-Length: 1_0\c\L",
                         "Content-Length: 5, 6\c\L", "Content-Length:\c\L",
                         "Content-Length: 3\c\LContent-Length: 3\c\L"]:
      check server.refused("POST /echo HTTP/1.1\c\LHost: t\c\L" & lengthFields &
                           "\c\Labc").status == "400"
    server.close()

  test "a POST without a body length is 411 and the connection stays usable":
    let server = startServer(echoHandler)
    let s = server.connectTo()
    check s.exchange("POST /echo HTTP/1.1\c\LHost: t\c\L\c\L").status == "411"
    check s.exchange("GET / HTTP/1.1\c\LHost: t\c\L\c\L").status == "200"
    s.close()
    server.close()

  test "a malformed request line or HTTP version is 400 and the listener keeps serving":
    let server = startServer(echoHandler)
    for requestLine in ["GET / HTTP/1", "GET / HTTP/", "GET / HTTP/11",
                        "GET / HTTP/1_1", "GET / HTTP/1.10", "GET / http/1.1",
                        "GET / HTTP/1.x", "GET /", "BREW / HTTP/1.1",
                        "GET  / HTTP/1.1", "GET / HTTP/1.1 extra"]:
      check server.refused(requestLine & "\c\LHost: t\c\L\c\L").status == "400"
    check server.stillServes()
    server.close()

  test "a malformed header field is 400":
    let server = startServer(echoHandler)
    for field in ["Transfer-Encoding : chunked", " Host: t", "No colon here",
                  ": no name"]:
      check server.refused("GET / HTTP/1.1\c\L" & field & "\c\L\c\L").status == "400"
    check server.stillServes()
    server.close()

  test "an over-long line, too many header lines or too large a head is 431":
    let server = startServer(echoHandler)
    let tooLongLine = "X-Long: " & 'a'.repeat(maxRequestLine + 10) & "\c\L"
    let tooManyLines = "X-Same: v\c\L".repeat(maxHeaderLines + 1)
    var tooManyBytes = ""
    for i in 0 ..< maxHeadBytes div 4000 + 1:
      tooManyBytes.add "X-" & $i & ": " & 'b'.repeat(4000) & "\c\L"
    for fields in [tooLongLine, tooManyLines, tooManyBytes]:
      check server.refused("GET / HTTP/1.1\c\L" & fields & "\c\L").status == "431"
    # A head just inside both limits is served.
    let s = server.connectTo()
    check s.exchange("GET / HTTP/1.1\c\L" & "X-Same: v\c\L".repeat(maxHeaderLines) &
                     "\c\L").status == "200"
    s.close()
    server.close()

  test "a handler that raises closes only its own connection":
    let server = startServer(echoHandler)
    let s = server.connectTo()
    waitFor s.send("GET /raise HTTP/1.1\c\LHost: t\c\L\c\L")
    check s.closedByPeer()
    s.close()
    check server.stillServes()
    server.close()

  test "the dev server's save endpoint receives the posted body":
    withFixtureDir:
      writeFixtureFile(fixtureDir, "index.md", "# Home\n")
      var saved = ""
      let ds = newDevServer(fixtureDir,
        saveHandler = proc(body: string): SaveResult =
          saved = body
          SaveResult(status: 200, contentType: "application/json",
                     body: "{\"ok\":true}"))
      let server = startServer(proc(req: Request) {.async, gcsafe.} =
        {.cast(gcsafe).}:
          await processRequest(ds, req))
      let payload = "{\"token\":\"accent\",\"value\":\"#4168cc\"}"
      let s = server.connectTo()
      let r = s.exchange("POST " & defaultSavePath & " HTTP/1.1\c\LHost: t\c\L" &
        "Content-Type: application/json\c\LContent-Length: " & $payload.len &
        "\c\L\c\L" & payload)
      check r.status == "200"
      check saved == payload
      s.close()
      server.close()
