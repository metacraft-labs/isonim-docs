## Phone navigation drawer on a real static build, in a headless browser
## with phone emulation (mobile flag, device width 390, touch). C-target:
## the suite builds the site and serves it; the browser work is
## `phone_nav_drawer.mjs`.
##
## Two checks, both of which fail on a tree that lacks the viewport tag or
## leaves the open drawer covering the menu button:
##   * the menu button is visible, and a tap at its position opens the drawer;
##   * a tap at its position while the drawer is open closes the drawer.
## The tap is a real touch at screen coordinates. A click sent to the
## element by script would still reach a covered button, so it is not used.

when defined(js):
  {.error: "test_phone_nav_drawer is a C-target-only suite".}

import std/[unittest, os, osproc]
import ../../src/build_site
import ../../src/core/config
import ./helpers/fixture_dir

proc runPhoneCheck(siteDir, mode: string) =
  let script = getCurrentDir() / "tests" / "docs" / "phone_nav_drawer.mjs"
  let cmd = "node " & quoteShell(script) & " " & quoteShell(siteDir) & " " & quoteShell(mode)
  let (output, code) = execCmdEx(cmd)
  checkpoint(output)
  check code == 0

suite "phone navigation drawer on a built page (headless Chrome, 390px, touch)":
  test "the menu button is visible and a tap at its position opens the drawer":
    withFixtureDir:
      let contentDir = fixtureDir / "content"
      writeFixtureFile(contentDir, "index.md", "# Home\n\nHome body with a [section](#home).")
      writeFixtureFile(contentDir, "guide.md", "# Guide\n\nGuide body.")
      let outDir = fixtureDir / "out"
      var cfg = docsConfig()
      cfg.appScriptHref = "/assets/app.js"
      let pages = buildSite(outDir = outDir, contentDir = contentDir, cfg = cfg,
                            clientEntry = "tests/fixtures/client-entry/client_bundle_entry.nim")
      check pages >= 2
      check fileExists(outDir / "index.html")
      runPhoneCheck(outDir, "open")

  test "a tap at the menu button position closes the open drawer":
    withFixtureDir:
      let contentDir = fixtureDir / "content"
      writeFixtureFile(contentDir, "index.md", "# Home\n\nHome body with a [section](#home).")
      writeFixtureFile(contentDir, "guide.md", "# Guide\n\nGuide body.")
      let outDir = fixtureDir / "out"
      var cfg = docsConfig()
      cfg.appScriptHref = "/assets/app.js"
      let pages = buildSite(outDir = outDir, contentDir = contentDir, cfg = cfg,
                            clientEntry = "tests/fixtures/client-entry/client_bundle_entry.nim")
      check pages >= 2
      runPhoneCheck(outDir, "close")
