## Phone and wide-screen navigation on a real static build, in a headless
## browser. C-target: the suite builds the site and serves it; the browser
## work is `phone_nav_drawer.mjs`.
##
## Checks:
##   * the menu button is visible, and a tap at its position opens the drawer;
##   * a tap at its position while the drawer is open closes the drawer;
##   * with the drawer closed at 390px, Shift+Tab from Menu does not jump to
##     the off-screen last link;
##   * on a wide screen, Tab from the last sidebar link does not focus the
##     hidden Menu button;
##   * without a client script, a sidebar link is reachable at 390px;
##   * on a wide screen the Menu button stays hidden and the sidebar stays
##     visible, including on a page with no client script.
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

proc writeNavFixture(contentDir: string) =
  writeFixtureFile(contentDir, "index.md", "# Home\n\nHome body with a [section](#home).")
  writeFixtureFile(contentDir, "guide.md", "# Guide\n\nGuide body.")

proc buildScriptedSite(outDir, contentDir: string): int =
  var cfg = docsConfig()
  cfg.appScriptHref = "/assets/app.js"
  buildSite(outDir = outDir, contentDir = contentDir, cfg = cfg,
            clientEntry = "tests/fixtures/client-entry/client_bundle_entry.nim")

suite "phone navigation drawer on a built page (headless Chrome, 390px, touch)":
  test "the menu button is visible and a tap at its position opens the drawer":
    withFixtureDir:
      let contentDir = fixtureDir / "content"
      writeNavFixture(contentDir)
      let outDir = fixtureDir / "out"
      let pages = buildScriptedSite(outDir, contentDir)
      check pages >= 2
      check fileExists(outDir / "index.html")
      runPhoneCheck(outDir, "open")

  test "a tap at the menu button position closes the open drawer":
    withFixtureDir:
      let contentDir = fixtureDir / "content"
      writeNavFixture(contentDir)
      let outDir = fixtureDir / "out"
      let pages = buildScriptedSite(outDir, contentDir)
      check pages >= 2
      runPhoneCheck(outDir, "close")

  test "Shift+Tab from the closed Menu button does not focus the off-screen last link":
    withFixtureDir:
      let contentDir = fixtureDir / "content"
      writeNavFixture(contentDir)
      let outDir = fixtureDir / "out"
      let pages = buildScriptedSite(outDir, contentDir)
      check pages >= 2
      runPhoneCheck(outDir, "tab-closed")

  test "on a wide screen Tab from the last sidebar link does not focus the hidden Menu button":
    withFixtureDir:
      let contentDir = fixtureDir / "content"
      writeNavFixture(contentDir)
      let outDir = fixtureDir / "out"
      let pages = buildScriptedSite(outDir, contentDir)
      check pages >= 2
      runPhoneCheck(outDir, "tab-wide")

  test "on a wide screen a scripted page keeps the sidebar and hides the Menu button":
    withFixtureDir:
      let contentDir = fixtureDir / "content"
      writeNavFixture(contentDir)
      let outDir = fixtureDir / "out"
      let pages = buildScriptedSite(outDir, contentDir)
      check pages >= 2
      runPhoneCheck(outDir, "wide-chrome")

suite "pages without a client script keep navigation reachable":
  test "default docsConfig at 390px shows a sidebar link that opens":
    withFixtureDir:
      let contentDir = fixtureDir / "content"
      writeNavFixture(contentDir)
      let outDir = fixtureDir / "out"
      let pages = buildSite(outDir = outDir, contentDir = contentDir, cfg = docsConfig())
      check pages >= 2
      check fileExists(outDir / "index.html")
      runPhoneCheck(outDir, "nojs-nav")

  test "scriptPolicy spNone at 390px shows a sidebar link that opens":
    withFixtureDir:
      let contentDir = fixtureDir / "content"
      writeNavFixture(contentDir)
      let outDir = fixtureDir / "out"
      var cfg = docsConfig()
      cfg.scriptPolicy = spNone
      cfg.appScriptHref = "/assets/app.js"
      let pages = buildSite(outDir = outDir, contentDir = contentDir, cfg = cfg)
      check pages >= 2
      runPhoneCheck(outDir, "nojs-nav")

  test "default docsConfig on a wide screen keeps the sidebar and hides the Menu button":
    withFixtureDir:
      let contentDir = fixtureDir / "content"
      writeNavFixture(contentDir)
      let outDir = fixtureDir / "out"
      let pages = buildSite(outDir = outDir, contentDir = contentDir, cfg = docsConfig())
      check pages >= 2
      runPhoneCheck(outDir, "wide-chrome")
