## A static build writes the content files its pages link to -- C-target only.
##
## The link check accepts a relative link to a file that exists in the content
## directory, so the build must serve that file at the URL the rendered link
## names, or the link passes the check and 404s on the built site. `buildSite`
## copies every content file a published page links to, byte for byte and
## unhashed, to the link's resolved path, and copies no content file that no
## published page links. See specs/features/cross-link-resolution-system.org,
## "Relative Links", and specs/features/static-asset-pipeline.org, "Files
## Linked From Content".
##
## Every build is a real `buildSite` into a real temp directory over real
## Markdown and real files; each check follows the href the rendered page
## carries to the file on disk. No mocks.

when defined(js):
  {.error: "test_linked_content_files is a C-target-only suite".}

import std/[unittest, os, strutils]
import isonim/static/exporter
import ../../src/core/config
import ../../src/build_site
import ./helpers/fixture_dir

const zipBytes = "PK\x03\x04\x00\x00binary\x00\xff\xfe zip bytes"
  ## Not text: the copy must keep every byte, NULs included.

proc writeFixture(dir: string) =
  writeFixtureFile(dir, "content" / "index.md",
    "---\ndescription: Home.\n---\n# Home\n\n" &
    "Get [the sample](downloads/sample.zip).\n\n" &
    "Read [the intro](guide/intro.md).\n\n" &
    # A link that names a page source as a file must not publish the source.
    "View [its source](guide/intro.md?raw) and [a draft's](guide/draft.md?raw).")
  writeFixtureFile(dir, "content" / "downloads" / "sample.zip", zipBytes)
  writeFixtureFile(dir, "content" / "guide" / "intro.md",
    "---\ndescription: Intro.\n---\n# Intro\n\n" &
    "See [the diagram](./diagram.svg?v=2#top) and [the sample](../downloads/sample.zip).")
  writeFixtureFile(dir, "content" / "guide" / "diagram.svg", "<svg/>")
  # Files no published page links: a stray file, and the attachment of a
  # draft, which no route publishes.
  writeFixtureFile(dir, "content" / "downloads" / "unlinked.zip", "not linked")
  writeFixtureFile(dir, "content" / "guide" / "notes.txt", "working notes")
  writeFixtureFile(dir, "content" / "guide" / "draft.md",
    "---\ndescription: Draft.\ndraft: true\n---\n# Draft\n\nGet [the secret](secret.zip).")
  writeFixtureFile(dir, "content" / "guide" / "secret.zip", "draft attachment")

proc siteConfig(basePath = ""): DocsConfig =
  result = docsConfig()
  result.siteTitle = "Linked Files"
  result.basePath = basePath
  result.baseUrl = "https://example.com" & basePath

proc servedFile(outDir, basePath, href: string): string =
  ## The file in `outDir` a host serving `outDir` at `basePath` answers
  ## `href` with: the href without its query and fragment, and without the
  ## base path it starts with.
  var path = href
  for sep in ['#', '?']:
    let i = path.find(sep)
    if i >= 0: path = path[0 ..< i]
  doAssert path.startsWith(basePath & "/"), "href " & href & " is not under " & basePath
  outDir / path[basePath.len + 1 .. ^1]

proc served(path: string): string =
  ## The content of the file at `path`, or a marker naming it when the build
  ## did not write it, so a failed check shows which file is missing.
  if fileExists(path): readFile(path) else: "<no file " & path & ">"

proc buildFixture(dir: string; basePath = ""): string =
  writeFixture(dir)
  result = dir / "out"
  check buildSite(outDir = result, contentDir = dir / "content",
                  assetsDir = dir / "no-assets", cfg = siteConfig(basePath)) == 2

suite "buildSite writes the content files its pages link to (C-target)":
  test "each linked file is written at the URL the rendered link points to":
    withFixtureDir:
      let outDir = buildFixture(fixtureDir)
      let home = readFile(outDir / "index.html")
      let intro = readFile(outDir / "guide" / "intro" / "index.html")
      require home.contains("href=\"/downloads/sample.zip\"")
      require intro.contains("href=\"/guide/diagram.svg?v=2#top\"")
      require intro.contains("href=\"/downloads/sample.zip\"")
      check served(servedFile(outDir, "", "/downloads/sample.zip")) == zipBytes
      check served(servedFile(outDir, "", "/guide/diagram.svg?v=2#top")) == "<svg/>"

  test "with a base path the link carries it and the file is at the path below it":
    withFixtureDir:
      let outDir = buildFixture(fixtureDir, "/docs")
      let home = readFile(outDir / "index.html")
      let intro = readFile(outDir / "guide" / "intro" / "index.html")
      require home.contains("href=\"/docs/downloads/sample.zip\"")
      require intro.contains("href=\"/docs/guide/diagram.svg?v=2#top\"")
      check served(servedFile(outDir, "/docs", "/docs/downloads/sample.zip")) == zipBytes
      check served(servedFile(outDir, "/docs", "/docs/guide/diagram.svg?v=2#top")) == "<svg/>"

  test "a content file no published page links is not written":
    withFixtureDir:
      let outDir = buildFixture(fixtureDir)
      # Control: the build did copy the linked files beside them.
      check fileExists(outDir / "downloads" / "sample.zip")
      check fileExists(outDir / "guide" / "diagram.svg")
      check not fileExists(outDir / "downloads" / "unlinked.zip")
      check not fileExists(outDir / "guide" / "notes.txt")
      # A draft is not published, so its attachment is not either.
      check not dirExists(outDir / "guide" / "draft")
      check not fileExists(outDir / "guide" / "secret.zip")
      # No page source is copied as a file, even through a link that names
      # it as one (`guide/intro.md?raw`, `guide/draft.md?raw`).
      require readFile(outDir / "index.html").contains("href=\"/guide/draft.md?raw\"")
      check not fileExists(outDir / "index.md")
      check not fileExists(outDir / "guide" / "intro.md")
      check not fileExists(outDir / "guide" / "draft.md")

  test "a link never copies a file from outside the content directory":
    withFixtureDir:
      writeFixture(fixtureDir)
      # A file beside the content directory, and a symbolic link to it inside.
      writeFixtureFile(fixtureDir, "outside.txt", "outside the content directory")
      createSymlink(fixtureDir / "outside.txt",
                    fixtureDir / "content" / "downloads" / "outside-link.txt")
      writeFixtureFile(fixtureDir, "content" / "guide" / "intro.md",
        "---\ndescription: Intro.\n---\n# Intro\n\n" &
        "See [above](../../outside.txt), [the link](../downloads/outside-link.txt) " &
        "and [the sample](../downloads/sample.zip).")
      let outDir = fixtureDir / "out"
      check buildSite(outDir = outDir, contentDir = fixtureDir / "content",
                      assetsDir = fixtureDir / "no-assets", cfg = siteConfig()) == 2
      let intro = readFile(outDir / "guide" / "intro" / "index.html")
      # A climb above the content root stays inside it.
      require intro.contains("href=\"/outside.txt\"")
      require intro.contains("href=\"/downloads/outside-link.txt\"")
      check fileExists(outDir / "downloads" / "sample.zip") # control
      check not fileExists(outDir / "outside.txt")
      check not fileExists(outDir / "downloads" / "outside-link.txt")
      check not symlinkExists(outDir / "downloads" / "outside-link.txt")

  test "a linked file at a page's path is a build error; one publicDir has is replaced":
    withFixtureDir:
      writeFixture(fixtureDir)
      writeFixtureFile(fixtureDir, "public" / "downloads" / "sample.zip", "public copy")
      let outDir = fixtureDir / "out"
      check buildSite(outDir = outDir, contentDir = fixtureDir / "content",
                      assetsDir = fixtureDir / "no-assets", publicDir = fixtureDir / "public",
                      cfg = siteConfig()) == 2
      check served(outDir / "downloads" / "sample.zip") == zipBytes
      # A content file the link names at the page `/guide/intro` writes.
      writeFixtureFile(fixtureDir, "content" / "guide" / "intro" / "index.html", "<p>clash</p>")
      writeFixtureFile(fixtureDir, "content" / "index.md",
        "---\ndescription: Home.\n---\n# Home\n\n" &
        "Read [the intro](guide/intro.md) and [the clash](guide/intro/index.html).")
      let clashOut = fixtureDir / "clash-out"
      expect ExportError:
        discard buildSite(outDir = clashOut, contentDir = fixtureDir / "content",
                          assetsDir = fixtureDir / "no-assets", cfg = siteConfig())
      check not dirExists(clashOut)

  test "a card icon's file is written at the URL its rendered <img src> names":
    # A card's `icon` names an image relative to the page source, as an
    # inline image does; the build serves it where the rendered icon points,
    # with or without a base path. A root-relative icon names a path on the
    # host, not a content file, and copies nothing.
    for basePath in ["", "/docs"]:
      withFixtureDir:
        writeFixture(fixtureDir)
        writeFixtureFile(fixtureDir, "content" / "guide" / "intro.md",
          "---\ndescription: Intro.\n---\n# Intro\n\n" &
          ":::cards\n" &
          ":::card title=\"Start\" icon=\"img/x.svg\" href=\"https://example.com/start\"\n" &
          "First steps.\n" &
          ":::card title=\"Host\" icon=\"/img/root.svg\" href=\"https://example.com/host\"\n" &
          "On the host.\n" &
          ":::\n")
        writeFixtureFile(fixtureDir, "content" / "guide" / "img" / "x.svg", "<svg id=\"x\"/>")
        writeFixtureFile(fixtureDir, "content" / "img" / "root.svg", "<svg id=\"root\"/>")
        let outDir = fixtureDir / "out"
        check buildSite(outDir = outDir, contentDir = fixtureDir / "content",
                        assetsDir = fixtureDir / "no-assets", cfg = siteConfig(basePath)) == 2
        let intro = readFile(outDir / "guide" / "intro" / "index.html")
        require intro.contains("<img src=\"" & basePath & "/guide/img/x.svg\"")
        check served(servedFile(outDir, basePath, basePath & "/guide/img/x.svg")) == "<svg id=\"x\"/>"
        require intro.contains("<img src=\"" & basePath & "/img/root.svg\"")
        check not fileExists(outDir / "img" / "root.svg")
