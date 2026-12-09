## A documentation site mounted under a path of a host site
## (`DocsConfig.mountedUnderHost`) -- C-target only.
##
## The host owns the deployment root, so the build writes none of the
## root-only files (`sitemap.xml`, `robots.txt`, `llms.txt`, `llms-full.txt`,
## `_headers`) and returns their content through `buildSite`'s `rootFiles`
## parameter instead. Every test is a real `buildSite` into real temp
## directories over real Markdown files. The reference for "what would have
## been written" is the same fixture built with the switch off, compared byte
## for byte, so nothing here is mocked or restated by hand.

when defined(js):
  {.error: "test_mounted_root_files is a C-target-only suite".}

import std/[unittest, os, strutils, algorithm]
import ../../src/core/config
import ../../src/build_site
import ./helpers/fixture_dir

const rootOnlyFiles = ["sitemap.xml", "robots.txt", "llms.txt", "llms-full.txt", "_headers"]

proc writeMountFixture(dir: string) =
  writeFixtureFile(dir, "content" / "index.md",
    "---\ndescription: Home.\n---\n# Home\n\nBody.")
  writeFixtureFile(dir, "content" / "guide" / "alpha.md",
    "---\norder: 1\ndescription: Alpha.\n---\n# Alpha\n\nBody.")
  writeFixtureFile(dir, "content" / "guide" / "beta.md",
    "---\norder: 2\ndescription: Beta.\n---\n# Beta\n\nBody.")

proc relFiles(dir: string): seq[string] =
  ## Every file under `dir`, as a sorted list of paths relative to it.
  for f in walkDirRec(dir):
    result.add f.relativePath(dir)
  result.sort()

proc sitemapLocs(sitemap: string): seq[string] =
  ## The `<loc>` values of a written `sitemap.xml`, in document order.
  var rest = sitemap
  while true:
    let a = rest.find("<loc>")
    if a < 0: break
    let b = rest.find("</loc>", a)
    result.add rest[a + "<loc>".len ..< b]
    rest = rest[b + "</loc>".len .. ^1]

proc llmsConfig(baseUrl: string; basePath = ""): DocsConfig =
  result = docsConfig()
  result.siteTitle = "Mounted Docs"
  result.siteDescription = "Docs served under a host site."
  result.baseUrl = baseUrl
  result.basePath = basePath
  result.emitLlmsTxt = true

suite "DocsConfig.mountedUnderHost -- root-only files go to the host (C-target)":
  test "switch on: no root-only file is written, and the returned content is what the switch-off build writes":
    withFixtureDir:
      writeMountFixture(fixtureDir)
      let contentDir = fixtureDir / "content"
      let offCfg = llmsConfig("https://example.test")
      var onCfg = offCfg
      onCfg.mountedUnderHost = true
      let outOff = fixtureDir / "off"
      let outOn = fixtureDir / "on"
      let offFiles = new(HostRootFiles)
      let onFiles = new(HostRootFiles)
      check buildSite(outDir = outOff, contentDir = contentDir, cfg = offCfg,
                      rootFiles = offFiles) > 0
      check buildSite(outDir = outOn, contentDir = contentDir, cfg = onCfg,
                      rootFiles = onFiles) > 0

      for f in rootOnlyFiles:
        check fileExists(outOff / f)  # control: the switch-off build writes it
        check not fileExists(outOn / f)

      # The per-page `.md` mirrors are not root-only: they stay.
      check fileExists(outOn / "index.md")
      check fileExists(outOn / "guide" / "alpha.md")

      let locs = sitemapLocs(readFile(outOff / "sitemap.xml"))
      check locs.len == 3
      check onFiles.pageUrls == locs
      check onFiles.llmsTxt == readFile(outOff / "llms.txt")
      check onFiles.llmsFullTxt == readFile(outOff / "llms-full.txt")
      check onFiles.headers == readFile(outOff / "_headers")
      check onFiles.llmsTxt.len > 0 and onFiles.llmsFullTxt.len > 0 and onFiles.headers.len > 0
      # `rootFiles` is filled whether or not the switch is on.
      check offFiles[] == onFiles[]

      # Every other file is byte-identical to the switch-off build.
      var expected: seq[string] = @[]
      for f in relFiles(outOff):
        if f notin rootOnlyFiles: expected.add f
      check relFiles(outOn) == expected
      for f in expected:
        check readFile(outOn / f) == readFile(outOff / f)

  test "switch on with a base path: the indexes are cited at the host's root, the mirrors under the base path":
    withFixtureDir:
      writeMountFixture(fixtureDir)
      var cfg = llmsConfig("https://example.test/docs", basePath = "/docs")
      cfg.mountedUnderHost = true
      let outDir = fixtureDir / "out"
      let files = new(HostRootFiles)
      check buildSite(outDir = outDir, contentDir = fixtureDir / "content", cfg = cfg,
                      rootFiles = files) > 0
      for f in rootOnlyFiles:
        check not fileExists(outDir / f)

      check files.pageUrls == @["https://example.test/docs/",
                                "https://example.test/docs/guide/alpha/",
                                "https://example.test/docs/guide/beta/"]
      check files.llmsTxt.contains("(https://example.test/docs/guide/alpha.md)")
      check files.llmsTxt.contains("(https://example.test/llms-full.txt)")
      check not files.llmsTxt.contains("/docs/llms-full.txt")
      check files.llmsFullTxt.contains("URL: https://example.test/docs/guide/alpha")
      check files.headers.contains(
        "Link: </llms.txt>; rel=\"describedby\"; type=\"text/plain\", </llms.txt>; rel=\"llms-txt\", </llms-full.txt>; rel=\"llms-full-txt\"")
      check files.headers.contains("\n/llms.txt\n  Content-Type: text/plain; charset=utf-8\n")
      check files.headers.contains("\n/llms-full.txt\n  Content-Type: text/plain; charset=utf-8\n")
      check files.headers.contains("\n/docs/*.md\n  Content-Type: text/markdown; charset=utf-8\n")
      check not files.headers.contains("/docs/llms")

      check fileExists(outDir / "guide" / "alpha.md")
      let page = readFile(outDir / "guide" / "alpha" / "index.html")
      check page.contains("<link rel=\"alternate\" type=\"text/markdown\" href=\"/docs/guide/alpha.md\">")
      check page.contains(
        "<link rel=\"describedby\" type=\"text/plain\" href=\"https://example.test/llms.txt\">")

  test "switch on with a base path and no absolute baseUrl: the build warns":
    # The describedby link needs `baseUrl`'s origin to name the host's root;
    # without one it would be prefixed with the base path like any other
    # root-relative link. The build still completes, and says so.
    var cfg = llmsConfig("", basePath = "/docs")
    cfg.mountedUnderHost = true
    check collectMountWarnings(cfg).len == 1
    cfg.baseUrl = "/docs"
    check collectMountWarnings(cfg).len == 1
    withFixtureDir:
      writeMountFixture(fixtureDir)
      let warnings = new(seq[string])
      check buildSite(outDir = fixtureDir / "out", contentDir = fixtureDir / "content",
                      cfg = cfg, warnings = warnings) > 0
      var mountHits = 0
      for w in warnings[]:
        if w.contains("needs an absolute http(s) baseUrl"): inc mountHits
      check mountHits == 1
    # Controls: an absolute baseUrl, no base path, no agent indexes, or not
    # mounted at all each leave nothing to warn about.
    cfg.baseUrl = "https://example.test/docs"
    check collectMountWarnings(cfg).len == 0
    var noBase = llmsConfig("", basePath = "")
    noBase.mountedUnderHost = true
    check collectMountWarnings(noBase).len == 0
    var noLlms = cfg
    noLlms.baseUrl = ""
    noLlms.emitLlmsTxt = false
    check collectMountWarnings(noLlms).len == 0
    let notMounted = llmsConfig("", basePath = "/docs")
    check collectMountWarnings(notMounted).len == 0

  test "switch on without emitLlmsTxt: the sitemap and robots.txt are withheld, the bodies are empty":
    withFixtureDir:
      writeMountFixture(fixtureDir)
      var cfg = docsConfig()
      cfg.baseUrl = "https://example.test/docs"
      cfg.basePath = "/docs"
      cfg.mountedUnderHost = true
      let outDir = fixtureDir / "out"
      let files = new(HostRootFiles)
      check buildSite(outDir = outDir, contentDir = fixtureDir / "content", cfg = cfg,
                      rootFiles = files) > 0
      for f in rootOnlyFiles:
        check not fileExists(outDir / f)
      check not fileExists(outDir / "index.md")
      check files.pageUrls.len == 3
      check files.llmsTxt == ""
      check files.llmsFullTxt == ""
      check files.headers == ""

  test "switch off: passing rootFiles changes nothing on disk":
    withFixtureDir:
      writeMountFixture(fixtureDir)
      let contentDir = fixtureDir / "content"
      let cfg = llmsConfig("https://example.test")
      let outPlain = fixtureDir / "plain"
      let outAsked = fixtureDir / "asked"
      check buildSite(outDir = outPlain, contentDir = contentDir, cfg = cfg) > 0
      check buildSite(outDir = outAsked, contentDir = contentDir, cfg = cfg,
                      rootFiles = new(HostRootFiles)) > 0
      check relFiles(outAsked) == relFiles(outPlain)
      for f in relFiles(outPlain):
        check readFile(outAsked / f) == readFile(outPlain / f)
      for f in rootOnlyFiles:
        check fileExists(outPlain / f)
