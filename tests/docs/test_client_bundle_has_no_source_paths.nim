## The client bundle a static build publishes names no source file -- C-target
## suite that drives a real `nim js` compile.
##
## A static build compiles the site's client entry into `assets/app.js` and
## publishes it. A debug compile records the absolute path of every source
## file in the bundle (for its stack and line traces), so a debug bundle
## would publish the build machine's directory layout -- a sandbox's source
## directory, a package-store path, a developer's home directory -- to every
## visitor, and is larger than it needs to be. The static build must publish
## a bundle that names no source path. See
## specs/features/static-asset-pipeline.org, "The Client Bundle".
##
## Every build is a real `buildSite` into a real temp directory, over real
## Markdown, compiling the committed client entry
## `tests/fixtures/client-entry/client_bundle_entry.nim` with the real `nim js`
## compiler; the checks read the hashed `app.js` the build wrote. No mocks.
##
## The client compile needs `../isonim/build/tailwind-styles.json` (see the
## `tailwind-bootstrap` recipe), so the Justfile runs this suite from
## `docs-test-js`, which depends on that recipe, although the suite itself
## is a C-target program.

when defined(js):
  {.error: "test_client_bundle_has_no_source_paths is a C-target-only suite".}

import std/[unittest, os, strutils]
import ../../src/core/config
import ../../src/build_site
import ./helpers/fixture_dir

const quoteChars = {'"', '\''}

proc isAbsolutePathText(s: string): bool =
  ## A POSIX absolute path (`/...`) or a Windows drive path (`C:\...`,
  ## `C:/...`).
  if s.len > 0 and s[0] == '/':
    return true
  s.len > 2 and s[0] in Letters and s[1] == ':' and s[2] in {'\\', '/'}

proc quotedAbsoluteNimPaths*(js: string): seq[string] =
  ## Every string literal in `js` that is an absolute path to a `.nim` file,
  ## such as `"/build/source/src/x.nim"`: for each `.nim` directly followed by
  ## a quote, walk back to the opening quote of the same kind.
  var i = js.find(".nim")
  while i >= 0:
    let closeAt = i + ".nim".len
    if closeAt < js.len and js[closeAt] in quoteChars:
      let q = js[closeAt]
      var openAt = i - 1
      while openAt >= 0 and js[openAt] != q and js[openAt] != '\n':
        dec openAt
      if openAt >= 0 and js[openAt] == q:
        let literal = js[openAt + 1 ..< closeAt]
        if isAbsolutePathText(literal):
          result.add literal
    i = js.find(".nim", i + 1)

proc repoRoot(): string =
  ## This checkout's root, absolute and normalized, as the compiler sees it.
  (currentSourcePath().parentDir / ".." / "..").absolutePath.normalizedPath

proc builtAppJs(outDir: string): string =
  ## The one hashed client bundle (`assets/app.<hash>.js`) the build wrote.
  var found: seq[string]
  for path in walkFiles(outDir / "assets" / "app*.js"):
    found.add path
  doAssert found.len == 1,
    "expected exactly one app*.js in " & (outDir / "assets") & ", found " & $found
  found[0]

suite "the scanner finds a quoted absolute .nim path (control for the build checks)":
  test "a debug-style frame record is found, a relative or unquoted name is not":
    check quotedAbsoluteNimPaths("var F = {filename: \"/build/x-source/src/a.nim\", line: 0};") ==
      @["/build/x-source/src/a.nim"]
    check quotedAbsoluteNimPaths("f('C:\\\\work\\\\b.nim')").len == 1
    check quotedAbsoluteNimPaths("var F = {filename: \"a.nim\"};").len == 0
    check quotedAbsoluteNimPaths("// see /x/a.nim for details").len == 0

suite "a static build publishes a client bundle that names no source path":
  test "app.js holds no absolute .nim path, no checkout path and no content-dir path":
    withFixtureDir:
      writeFixtureFile(fixtureDir, "content" / "index.md",
        "---\ndescription: Home.\n---\n# Home\n\nA page with a client bundle.")
      writeFixtureFile(fixtureDir, "content" / "guide" / "intro.md",
        "---\ndescription: Intro.\n---\n# Intro\n\nA second page.")
      let contentDir = fixtureDir / "content"
      let outDir = fixtureDir / "public"
      let pages = buildSite(outDir = outDir, contentDir = contentDir,
                            cfg = docsConfig(),
                            assetsDir = repoRoot() / "assets",
                            clientEntry = repoRoot() / "tests" / "fixtures" /
                              "client-entry" / "client_bundle_entry.nim")
      check pages >= 2
      let appJs = builtAppJs(outDir)
      let js = readFile(appJs)
      checkpoint "client bundle " & appJs & ": " & $js.len & " bytes"
      echo "  client bundle: ", js.len, " bytes"
      # Positive control: this is the compiled client, not an empty stub. The
      # id is one the client looks up to wire the search box.
      check js.len > 0
      check js.contains("docs-search-input")
      let paths = quotedAbsoluteNimPaths(js)
      checkpoint "quoted absolute .nim paths: " & $paths.len &
        (if paths.len > 0: " (first: " & paths[0] & ")" else: "")
      check paths.len == 0
      check not js.contains(repoRoot())
      check not js.contains(contentDir.absolutePath.normalizedPath)
      check not js.contains(fixtureDir)
