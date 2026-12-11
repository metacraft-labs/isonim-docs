## Both `isonim-docs` HTTP listeners bound request reading -- C-target only.
##
## Builds the real `isonim-docs` binary (`src/cli.nim`) and runs each
## listener as a child process over a hermetic mini-site: `serve` (the
## static preview) and `dev` (the live-reloading dev server, the one the
## self-documentation site and the design editor run too). Each is driven
## with raw HTTP/1.1 over a real socket:
##
##   * a plain `GET /` is answered `200` (the control);
##   * a `POST` whose chunked body announces a `7fffffffffff`-byte chunk is
##     answered `411` (naming `Transfer-Encoding`), and afterwards the
##     server process is still running and answers the next request `200`;
##   * `Transfer-Encoding` on a `GET` is refused the same way, since the
##     reader decodes no transfer coding at all;
##   * a request line with a malformed HTTP version is answered `400`, and
##     the process keeps serving;
##   * a `Content-Length` above the body limit is answered `413`.
##
## `std/asynchttpserver` reads a chunked body by allocating each announced
## chunk size up front, with no limit, so a listener that reads requests
## with it ends at the first oversized chunk; `src/bounded_http.nim` reads
## the request head itself and refuses the transfer coding before any body
## byte is read.

when defined(js):
  {.error: "test_request_body_bounds is a C-target-only suite (it runs the isonim-docs binary)".}

import std/[unittest, os, osproc, net, strutils, times]
import ./helpers/fixture_dir

const repoRoot = currentSourcePath().parentDir() / ".." / ".."

const
  getRoot = "GET / HTTP/1.1\c\LHost: 127.0.0.1\c\LConnection: close\c\L\c\L"
  hugeChunkPost =
    "POST / HTTP/1.1\c\LHost: 127.0.0.1\c\LTransfer-Encoding: chunked\c\L\c\L" &
    "7fffffffffff\c\L"
  chunkedGet =
    "GET / HTTP/1.1\c\LHost: 127.0.0.1\c\LTransfer-Encoding: chunked\c\L\c\L" &
    "7fffffffffff\c\L"
  shortVersion = "GET / HTTP/1\c\LHost: 127.0.0.1\c\L\c\L"
  overLimitPost =
    "POST / HTTP/1.1\c\LHost: 127.0.0.1\c\LContent-Length: 99999999999\c\L\c\L"

type Answer = tuple[status, body: string]

proc buildCli(outBin: string): tuple[log: string, code: int] =
  ## Compiles `src/cli.nim` from the repository root, so its `config.nims`
  ## applies exactly as for the shipped binary.
  let nimExe = findExe("nim")
  if nimExe.len == 0:
    return ("nim not found on PATH (enter the dev shell)", 1)
  let cmd = quoteShellCommand([nimExe, "c", "--hints:off", "--warnings:off",
                               "-o:" & outBin, repoRoot / "src" / "cli.nim"])
  let (log, code) = execCmdEx(cmd, workingDir = repoRoot)
  (log, code)

proc freePort(): int =
  ## A loopback port no one listens on right now.
  let s = newSocket()
  defer: s.close()
  s.bindAddr(Port(0), "127.0.0.1")
  s.getLocalAddr()[1].int

proc waitUntilListening(server: Process; port: int; seconds = 120.0): bool =
  ## True once `port` accepts connections; false if the process ends first
  ## or the time runs out.
  let deadline = epochTime() + seconds
  while epochTime() < deadline:
    if not server.running:
      return false
    let probe = newSocket()
    try:
      probe.connect("127.0.0.1", Port(port), timeout = 500)
      return true
    except CatchableError:
      sleep(50)
    finally:
      probe.close()
  false

proc ask(port: int; request: string; timeoutMs = 10_000): Answer =
  ## Sends `request` on a new connection and returns the response's status
  ## code and body ("" status when the connection fails or closes without
  ## an answer).
  let s = newSocket()
  try:
    s.connect("127.0.0.1", Port(port), timeout = timeoutMs)
    s.send(request)
    let statusLine = s.recvLine(timeout = timeoutMs)
    if not statusLine.startsWith("HTTP/1.1 ") or statusLine.len < 12:
      return
    result.status = statusLine[9 .. 11]
    var length = 0
    while true:
      let line = s.recvLine(timeout = timeoutMs)
      if line.len == 0 or line == "\c\L":
        break
      if line.toLowerAscii.startsWith("content-length:"):
        length = parseInt(line[len("content-length:") .. ^1].strip)
    if length > 0:
      result.body = s.recv(length, timeout = timeoutMs)
  except CatchableError:
    discard
  finally:
    s.close()

proc stop(server: Process) =
  if server.running:
    server.terminate()
    discard server.waitForExit(5_000)
  server.close()

proc describe(server: Process): string =
  if server.running: "server running"
  else: "server exited with code " & $server.peekExitCode()

proc writeMiniSite(contentDir: string) =
  writeFixtureFile(contentDir, "index.md", "# Fixture Home\n\nServed page.")
  writeFixtureFile(contentDir, "guide/alpha.md", "# Alpha\n\nAlpha body.")

let workDir = newFixtureDir("isonim_docs_body_bounds_")
let cliBin = workDir / "isonim-docs"
let build = buildCli(cliBin)

proc startListener(subcommand, site: string): tuple[server: Process, port: int, ready: bool] =
  ## Starts `isonim-docs <subcommand>` on a free port; tries another port
  ## when the child cannot listen (another process took the port meanwhile).
  for attempt in 1 .. 3:
    let port = freePort()
    let server = startProcess(cliBin, workingDir = site,
      args = [subcommand, "--content-dir=" & site / "content",
              "--out-dir=" & site / "public", "--port=" & $port,
              "--no-color"],
      options = {poParentStreams})
    if waitUntilListening(server, port):
      return (server, port, true)
    echo "isonim-docs ", subcommand, " did not start listening on ", port,
      " (", describe(server), ")"
    stop(server)
  echo build.log

template listenerSuite(title: string; subcommand: string) =
  suite title:
    let site = workDir / subcommand
    writeMiniSite(site / "content")
    var server: Process
    var port = 0
    var ready = false
    if build.code == 0:
      (server, port, ready) = startListener(subcommand, site)
    else:
      echo "building the CLI failed:\n", build.log

    test "a plain GET / is answered 200 (control)":
      check ready
      check ask(port, getRoot).status == "200"

    test "a 7fffffffffff-byte chunk is refused with 411 and the process keeps serving":
      check ready
      let answer = ask(port, hugeChunkPost)
      check answer.status == "411"
      check "Transfer-Encoding" in answer.body
      if ready: checkpoint describe(server)
      check ready and server.running
      check ask(port, getRoot).status == "200"

    test "Transfer-Encoding on a GET is refused with 411 too":
      check ready
      let answer = ask(port, chunkedGet)
      check answer.status == "411"
      check "Transfer-Encoding" in answer.body
      if ready: checkpoint describe(server)
      check ready and server.running
      check ask(port, getRoot).status == "200"

    test "a malformed HTTP version is answered 400 and the process keeps serving":
      check ready
      check ask(port, shortVersion).status == "400"
      if ready: checkpoint describe(server)
      check ready and server.running
      check ask(port, getRoot).status == "200"

    test "a Content-Length over the body limit is answered 413":
      check ready
      check ask(port, overLimitPost).status == "413"
      check ready and server.running
      check ask(port, getRoot).status == "200"

    if ready:
      stop(server)

listenerSuite("isonim-docs serve (static preview) bounds request reading",
              "serve")
listenerSuite("isonim-docs dev (dev server) bounds request reading", "dev")

removeFixtureDir(workDir)
