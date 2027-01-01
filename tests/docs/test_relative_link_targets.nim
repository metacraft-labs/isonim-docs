## The link check covers every relative link, not only links to `.md`
## pages -- C-target only (it reads a real content directory).
##
## A relative link resolves against its page's directory to a path inside the
## content root. A target with a file extension names a file, which must
## exist in the content directory; a target without one names a page route,
## which must be a route of the site. A target that climbs above the content
## root keeps its leading `..` segments and names no page or file inside the
## content root, so it is always reported as broken. See
## specs/features/cross-link-resolution-system.org, "Relative Links".
##
## Every check runs `checkContentGraph` / `validateContentGraph` over real
## Markdown and real files in a real temp directory. No mocks.

when defined(js):
  {.error: "test_relative_link_targets is a C-target-only suite".}

import std/[unittest, os, strutils, algorithm]
import ../../src/core/routes
import ../../src/core/references
import ./helpers/fixture_dir

proc writeFixture(dir: string) =
  writeFixtureFile(dir, "content" / "index.md",
    "---\ndescription: Home.\n---\n# Home\n\n" &
    "Get [the sample](downloads/sample.zip) or [the missing one](downloads/missing.zip).\n\n" &
    "Read [the intro](guide/intro.md).")
  writeFixtureFile(dir, "content" / "downloads" / "sample.zip", "zip bytes")
  writeFixtureFile(dir, "content" / "guide" / "intro.md",
    "---\ndescription: Intro.\n---\n# Intro\n\n" &
    "See [the diagram](./diagram.svg), [it again](diagram.svg?v=2#top), " &
    "[the sample](../downloads/sample.zip) and [home](../index.md).\n\n" &
    "Outside the docs: [examples](../../examples/) and [the licence](../../LICENSE.txt).")
  writeFixtureFile(dir, "content" / "guide" / "diagram.svg", "<svg/>")

proc issueLines(issues: seq[ReferenceIssue]): seq[string] =
  for issue in issues:
    result.add formatReferenceIssue(issue)
  result.sort()

suite "link check: relative links that resolve to no page and no file":
  test "every relative link that names nothing is reported with file, line and target; the rest pass":
    withFixtureDir:
      writeFixture(fixtureDir)
      let contentDir = fixtureDir / "content"
      let issues = checkContentGraph(contentDir, buildManifestFromContent(contentDir))
      check issueLines(issues) == @[
        "guide/intro.md:4: broken reference to \"/../LICENSE.txt\" " &
          "(no page or file in the content root serves this target)",
        "guide/intro.md:4: broken reference to \"/../examples\" " &
          "(no known route serves this target)",
        "index.md:4: broken reference to \"/downloads/missing.zip\" " &
          "(no page or file in the content root serves this target)",
      ]

  test "validateContentGraph fails the build when the only broken link is to a missing file":
    withFixtureDir:
      writeFixtureFile(fixtureDir, "content" / "index.md",
        "---\ndescription: Home.\n---\n# Home\n\nGet [the sample](downloads/sample.zip).")
      let contentDir = fixtureDir / "content"
      expect BrokenReferenceError:
        validateContentGraph(contentDir, buildManifestFromContent(contentDir))
      # Control: with the file in place, the same page passes.
      writeFixtureFile(fixtureDir, "content" / "downloads" / "sample.zip", "zip bytes")
      validateContentGraph(contentDir, buildManifestFromContent(contentDir))

  test "once the targets exist, in-root links pass while links climbing above the content root still fail (control)":
    withFixtureDir:
      writeFixture(fixtureDir)
      writeFixtureFile(fixtureDir, "content" / "downloads" / "missing.zip", "zip bytes")
      writeFixtureFile(fixtureDir, "content" / "LICENSE.txt", "licence")
      writeFixtureFile(fixtureDir, "content" / "examples" / "index.md",
        "---\ndescription: Examples.\n---\n# Examples\n\nBody.")
      let contentDir = fixtureDir / "content"
      let issues = checkContentGraph(contentDir, buildManifestFromContent(contentDir))
      check issueLines(issues) == @[
        "guide/intro.md:4: broken reference to \"/../LICENSE.txt\" " &
          "(no page or file in the content root serves this target)",
        "guide/intro.md:4: broken reference to \"/../examples\" " &
          "(no known route serves this target)",
      ]
