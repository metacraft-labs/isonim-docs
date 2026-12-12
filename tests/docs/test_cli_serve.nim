## `isonim-docs serve` keeps every answer inside the output directory and
## listens on loopback unless `--host` says otherwise. C-target only.
##
## The path rules are checked on `resolveServePath`, the one function the
## static server answers every request through, over a REAL output directory
## (`site/public`) with a file next to it (`site/outside.txt`) and symlinks
## inside it. The bind is checked on the listening socket's own local address,
## as the operating system reports it. `test_cli_serve_binary.nim` drives the
## same rules end to end through the built binary over raw HTTP.

when defined(js):
  {.error: "test_cli_serve is a C-target-only suite (cli.nim is a server/SSG entry point)".}

import std/[unittest, os, strutils, tables, asynchttpserver, asyncnet,
            importutils, nativesockets]
import ../../src/cli
import ../../src/dev_server
import ../../src/core/config
import ./helpers/fixture_dir

proc boundHost(http: AsyncHttpServer): string =
  ## The address the listener is bound to, read back from its socket.
  privateAccess(AsyncHttpServer)
  getLocalAddr(http.socket)[0]

proc noFlags(): Table[string, string] = initTable[string, string]()

template withServeTree(body: untyped) =
  ## Injects `outDir` (`<fixture>/site/public`, a built-looking output tree)
  ## and `outside` (`<fixture>/site/outside.txt`, a file next to it).
  withFixtureDir:
    let outDir {.inject.} = fixtureDir / "site" / "public"
    let outside {.inject.} = fixtureDir / "site" / "outside.txt"
    writeFixtureFile(outDir, "index.html", "<h1>home</h1>")
    writeFixtureFile(outDir, "guide/x/index.html", "<h1>x</h1>")
    writeFixtureFile(outDir, "assets/style.css", "body {}")
    writeFile(outside, "OUTSIDE")
    body

proc checkAll(outDir: string; paths: openArray[string];
              want: ServeLookupKind) =
  for p in paths:
    let got = resolveServePath(outDir, p)
    checkpoint("request path " & p & " -> " & $got.kind & " " & got.path)
    check got.kind == want

suite "isonim-docs serve: request paths stay inside the output directory":

  test "pages, nested pages and assets are served (control)":
    withServeTree:
      let root = expandFilename(outDir)
      for (p, want) in [("/", "index.html"),
                        ("/guide/x", "guide/x/index.html"),
                        ("/guide/x/", "guide/x/index.html"),
                        ("/assets/style.css", "assets/style.css"),
                        ("/assets/st%79le.css", "assets/style.css")]:
        let got = resolveServePath(outDir, p)
        checkpoint("request path " & p)
        check got.kind == slFound
        check got.path == root / want
      checkAll(outDir, ["/missing.css", "/guide/none"], slMissing)

  test "parent-directory segments are refused":
    withServeTree:
      checkAll(outDir, ["/../outside.txt", "/assets/../../outside.txt",
                        "/..", "../outside.txt", "/guide/../index.html",
                        "/./index.html"], slRefused)

  test "encoded traversal is refused":
    withServeTree:
      checkAll(outDir, ["/%2e%2e/outside.txt", "/%2E%2E/outside.txt",
                        "/.%2e/outside.txt", "/..%2foutside.txt",
                        "/..%2Foutside.txt", "/%2e%2e%2foutside.txt",
                        "/assets%2f..%2f..%2foutside.txt",
                        "/..%5coutside.txt", "/%2e%2e%5coutside.txt"],
               slRefused)

  test "double-encoded traversal is refused":
    withServeTree:
      checkAll(outDir, ["/%252e%252e/outside.txt", "/..%252foutside.txt",
                        "/%252e%252e%252foutside.txt",
                        "/%25%32%65%25%32%65/outside.txt"], slRefused)

  test "malformed percent-encoding and NUL bytes are refused":
    withServeTree:
      checkAll(outDir, ["/%", "/%2", "/%zz/index.html", "/index.html%00",
                        "/%00/index.html"], slRefused)

  test "absolute paths are refused or stay under the output directory":
    withServeTree:
      # The whole absolute path in one encoded segment.
      checkAll(outDir, ["/" & outside.replace("/", "%2F"),
                        "/%2Fetc%2Fpasswd"], slRefused)
      # A plain absolute path is a URL path like any other: it names a file
      # UNDER the output directory, which does not exist there.
      checkAll(outDir, ["/" & outside, outside], slMissing)

  test "a symlink that leads out of the output directory is refused":
    withServeTree:
      createSymlink(outside, outDir / "leak.txt")              # absolute target
      createSymlink("../outside.txt", outDir / "rel-leak.txt") # relative target
      createSymlink(outside.parentDir, outDir / "linked")      # a directory
      checkAll(outDir, ["/leak.txt", "/rel-leak.txt", "/linked/outside.txt"],
               slRefused)

  test "a symlink that stays inside the output directory is served (control)":
    withServeTree:
      createSymlink("assets/style.css", outDir / "alias.css")
      let got = resolveServePath(outDir, "/alias.css")
      check got.kind == slFound
      check got.path == expandFilename(outDir) / "assets" / "style.css"

  test "an output directory reached through a symlink still serves its files":
    withServeTree:
      let viaLink = fixtureDir / "public-link"
      createSymlink(outDir, viaLink)
      check resolveServePath(viaLink, "/assets/style.css").kind == slFound
      check resolveServePath(viaLink, "/../outside.txt").kind == slRefused

  test "a missing output directory serves nothing":
    withFixtureDir:
      check resolveServePath(fixtureDir / "absent", "/").kind == slMissing

suite "isonim-docs serve: binds loopback unless --host widens it":

  test "the resolved config binds 127.0.0.1 by default":
    check resolveConfig(docsConfig(), noFlags(), noFlags()).host == "127.0.0.1"

  test "the listener binds 127.0.0.1 by default":
    let http = listenStatic(0)
    defer: http.close()
    check boundHost(http) == "127.0.0.1"

  test "an explicit --host widens the bind; a .env HOST does not":
    let env = {"HOST": "0.0.0.0"}.toTable
    check resolveConfig(docsConfig(), env, noFlags()).host == "127.0.0.1"
    let rc = resolveConfig(docsConfig(), env,
                           parseArgs(@["serve", "--host=0.0.0.0"]).flags)
    check rc.host == "0.0.0.0"
    # The same probe sees a wide bind, so the loopback checks above can fail.
    let http = listenStatic(0, rc.host)
    defer: http.close()
    check boundHost(http) == "0.0.0.0"

  test "a bare --host keeps loopback":
    let flags = parseArgs(@["serve", "--host"]).flags
    check resolveConfig(docsConfig(), noFlags(), flags).host == "127.0.0.1"

  test "an IPv6 --host is taken with or without URL brackets":
    for flag in ["--host=::1", "--host=[::1]"]:
      let flags = parseArgs(@["serve", flag]).flags
      checkpoint flag
      check resolveConfig(docsConfig(), noFlags(), flags).host == "::1"

  test "dev and serve bind IPv6 addresses over IPv6, all else over IPv4":
    check bindDomain("::1") == AF_INET6
    check bindDomain("::") == AF_INET6
    check bindDomain("127.0.0.1") == AF_INET
    check bindDomain("0.0.0.0") == AF_INET
    check bindDomain("localhost") == AF_INET

  test "serve reports the loopback address, and warns when --host widens it":
    withFixtureDir:
      writeFixtureFile(fixtureDir / "content", "index.md", "# Home\n\nHello.")
      let common = @["serve", "--content-dir=" & (fixtureDir / "content"),
                     "--out-dir=" & (fixtureDir / "out"), "--port=8123"]
      var io = initCliIo()
      check runCli(io, common) == 0
      check io.outLines.join("\n").contains("http://127.0.0.1:8123")
      check io.errLines.join("\n").len == 0
      var wide = initCliIo()
      check runCli(wide, common & @["--host=0.0.0.0"]) == 0
      check wide.outLines.join("\n").contains("http://0.0.0.0:8123")
      check wide.errLines.join("\n").contains("reachable from other machines")
