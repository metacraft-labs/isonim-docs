## `isonim-docs serve`, end to end: the real binary is compiled, started over
## a site scaffolded by its own `init`, and asked over raw HTTP for files
## outside its output directory. Nothing outside is ever answered; the site
## itself is. C-target only.
##
## Raw sockets, not an HTTP client: clients normalise `..` away before they
## send, and the point is what the server does with requests that were not
## normalised. On Linux the bind is also probed through 127.0.0.2: all of
## 127.0.0.0/8 is local there, but `serve` binds 127.0.0.1 only, so just a
## listener bound to every interface would accept that connection (a
## positive control shows the probe does reach such a listener).
## `test_cli_serve.nim` covers the same rules on `resolveServePath` and the
## listener's bound address directly, on every platform.

when defined(js):
  {.error: "test_cli_serve_binary is a C-target-only suite (it runs the CLI binary)".}

import std/[unittest, os, osproc, net, strutils, times]
import ./helpers/fixture_dir

const repoRoot = currentSourcePath().parentDir() / ".." / ".."

proc freePort(): Port =
  let s = newSocket()
  defer: s.close()
  s.bindAddr(Port(0), "127.0.0.1")
  s.getLocalAddr()[1]

proc canConnect(host: string; port: Port): bool =
  let s = newSocket()
  defer: s.close()
  try:
    s.connect(host, port, timeout = 2000)
    true
  except OSError, TimeoutError:
    false

proc rawGet(port: Port; target: string): tuple[status: int; body: string] =
  ## Sends `target` verbatim as the request target; status 0 when the server
  ## could not be reached or answered nothing parseable.
  let s = newSocket(buffered = false)
  defer: s.close()
  var resp = ""
  try:
    s.connect("127.0.0.1", port, timeout = 5000)
    s.send("GET " & target & " HTTP/1.1\r\nHost: localhost\r\n" &
           "Connection: close\r\n\r\n")
    while true:
      let chunk = s.recv(4096, timeout = 10_000)
      if chunk.len == 0: break
      resp.add chunk
  except OSError, TimeoutError:
    discard
  let head = resp.split("\r\n", 1)[0].split(' ')
  if head.len >= 2 and head[0].startsWith("HTTP/"):
    try: result.status = parseInt(head[1])
    except ValueError: discard
  let sep = resp.find("\r\n\r\n")
  if sep >= 0: result.body = resp[sep + 4 .. ^1]

proc servesHome(port: Port): bool =
  ## True once `serve` answers `/` with the scaffolded home page: not merely
  ## any listener on the port, nor a TCP self-connect to a free port.
  let home = rawGet(port, "/")
  home.status == 200 and home.body.contains("scaffolded by")

let nimExe = findExe("nim")
doAssert nimExe.len > 0, "the dev shell provides nim"
let work = newFixtureDir("isonim_docs_serve_binary_")
let bin = work / "isonim-docs"
let site = work / "site"
let outside = site / "outside.txt"
var server: Process

try:
  let (buildLog, buildCode) = execCmdEx(
    quoteShellCommand([nimExe, "c", "--hints:off", "-o:" & bin,
                       repoRoot / "src" / "cli.nim"]),
    workingDir = repoRoot)
  doAssert buildCode == 0, "building the CLI failed:\n" & buildLog
  let (initLog, initCode) = execCmdEx(
    quoteShellCommand([bin, "init", site, "--no-color"]))
  doAssert initCode == 0, "init failed:\n" & initLog
  writeFile(outside, "OUTSIDE-MARKER")

  # `serve` builds `public/` first and only then listens, so once it
  # answers with the home page the output tree is complete.
  let port = freePort()
  server = startProcess(bin, workingDir = site,
                        args = ["serve", "--port=" & $port, "--no-color"],
                        options = {poParentStreams})
  let deadline = epochTime() + 120
  while not servesHome(port):
    doAssert server.running, "isonim-docs serve exited before listening"
    doAssert epochTime() < deadline, "isonim-docs serve never started listening"
    sleep 100

  let pub = site / "public"
  writeFile(pub / "inside.txt", "INSIDE-MARKER")
  createSymlink("inside.txt", pub / "alias.txt")
  createSymlink(outside, pub / "leak.txt")
  createSymlink("../outside.txt", pub / "rel-leak.txt")
  createSymlink(site, pub / "linked")

  suite "isonim-docs serve (the built binary over raw HTTP)":

    test "the site and files inside the output directory are served (control)":
      let home = rawGet(port, "/")
      check home.status == 200
      check home.body.contains("<html")
      for target in ["/inside.txt", "/alias.txt"]:
        let r = rawGet(port, target)
        checkpoint(target & " -> " & $r.status)
        check r.status == 200
        check r.body.contains("INSIDE-MARKER")

    test "traversal, encoded traversal and symlinks out are all answered 404":
      # The temp path goes into a raw request line, where a space would end
      # the target early.
      let outsidePath = outside.replace(" ", "%20")
      for target in [
          "/../outside.txt", "/assets/../../outside.txt",
          "http://localhost/../outside.txt",
          "/%2e%2e/outside.txt", "/%2E%2E%2Foutside.txt", "/..%2foutside.txt",
          "/%252e%252e/outside.txt", "/..%252foutside.txt",
          "/..%5coutside.txt",
          "/" & outsidePath.replace("/", "%2F"), "/" & outsidePath,
          "http://localhost" & outsidePath,   # the absolute path as the URL path
          "/leak.txt", "/rel-leak.txt", "/linked/outside.txt"]:
        let r = rawGet(port, target)
        checkpoint(target & " -> " & $r.status & " " & r.body)
        check r.status == 404
        check not r.body.contains("OUTSIDE-MARKER")

    test "the server listens on loopback only":
      check canConnect("127.0.0.1", port)
      when defined(linux):
        # Positive control: here the probe does reach a listener bound to
        # every interface, so its refusal below is meaningful.
        let wide = newSocket()
        defer: wide.close()
        wide.bindAddr(Port(0), "0.0.0.0")
        wide.listen()
        check canConnect("127.0.0.2", wide.getLocalAddr()[1])
        check not canConnect("127.0.0.2", port)
finally:
  if server != nil:
    server.terminate()
    discard server.waitForExit(10_000)
    if server.running:
      server.kill()
      discard server.waitForExit(10_000)
    server.close()
  removeFixtureDir(work)
