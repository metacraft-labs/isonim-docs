## Section labels (`DocsConfig.sectionLabels`) suite -- DUAL-TARGET:
## both `nim c -r` and `nim js -r` must pass.
##
## A section is shown under its humanized key ("api" -> "Api") unless the
## site's `sectionLabels` names it ("api" -> "API Reference"). The
## ViewModel half (sidebar headings, breadcrumb section crumbs) is pure, so
## it runs on both targets. The build half is a real `buildSite` into a real
## temp directory over real Markdown files (C target only: it needs the
## filesystem), and reads the label back out of the written HTML and
## `llms.txt`. Nothing is mocked.

import std/[unittest, strutils, tables]
import ../../src/core/navigation_vm

when not defined(js):
  import std/os
  import ../../src/core/config
  import ../../src/build_site
  import ./helpers/fixture_dir

proc sectionByKey(sections: seq[NavSection]; key: string): NavSection =
  ## Depth-first search of the sidebar tree for the node whose full key is
  ## `key`; a zero value (empty key) when there is none.
  for s in sections:
    if s.key == key: return s
    let found = sectionByKey(s.children, key)
    if found.key.len > 0: return found

let pages = @[
  NavPage(routePath: "/", title: "Home", section: "", order: 0, slug: "index"),
  NavPage(routePath: "/api/overview", title: "Overview", section: "api", order: 1, slug: "overview"),
  NavPage(routePath: "/guide/intro", title: "Intro", section: "guide", order: 1, slug: "intro"),
  NavPage(routePath: "/guide/advanced/tips", title: "Tips", section: "guide/advanced",
          order: 1, slug: "tips"),
  NavPage(routePath: "/guide/deep-dive/more", title: "More", section: "guide/deep-dive",
          order: 1, slug: "more"),
]
let labels = {"api": "API Reference", "guide/advanced": "Advanced Topics"}.toTable

suite "section labels -- navigation ViewModels (dual-target)":
  test "the sidebar heading of a listed section is its label; an unlisted one stays humanized":
    let sidebar = buildSidebar(pages, "/api/overview", sectionLabels = labels)
    check sectionByKey(sidebar.sections, "api").title == "API Reference"
    check sectionByKey(sidebar.sections, "guide").title == "Guide"

  test "a nested section is labelled by its full key; an unlisted nested one keeps its last segment":
    let sidebar = buildSidebar(pages, "/guide/intro", sectionLabels = labels)
    check sectionByKey(sidebar.sections, "guide/advanced").title == "Advanced Topics"
    check sectionByKey(sidebar.sections, "guide/deep-dive").title == "Deep Dive"

  test "the breadcrumb section crumb is the label, or the humanized full key when unlisted":
    let api = buildBreadcrumbs(pages, "/api/overview", sectionLabels = labels)
    check api.len == 3
    check api[1].title == "API Reference"
    # `pages` has no `/api` index page, so the crumb is named, not linked.
    check api[1].routePath == ""
    check buildBreadcrumbs(pages, "/guide/intro", sectionLabels = labels)[1].title == "Guide"
    check buildBreadcrumbs(pages, "/guide/advanced/tips", sectionLabels = labels)[1].title ==
      "Advanced Topics"
    check buildBreadcrumbs(pages, "/guide/deep-dive/more", sectionLabels = labels)[1].title ==
      "Guide Deep Dive"

  test "buildNavigationViewModel carries the labels into the sidebar and breadcrumbs; prev/next name pages":
    let nav = buildNavigationViewModel(pages, "/api/overview", sectionLabels = labels)
    check sectionByKey(nav.sidebar.sections, "api").title == "API Reference"
    check nav.breadcrumbs[1].title == "API Reference"
    check nav.previous.title == "Home"
    check nav.next.title == "Intro"

  test "without labels every section keeps its humanized key (the default is unchanged)":
    let nav = buildNavigationViewModel(pages, "/api/overview")
    check sectionByKey(nav.sidebar.sections, "api").title == "Api"
    check sectionByKey(nav.sidebar.sections, "guide/advanced").title == "Advanced"
    check nav.breadcrumbs[1].title == "Api"

when not defined(js):
  proc writeLabelFixture(dir: string) =
    writeFixtureFile(dir, "content" / "index.md",
      "---\ndescription: Home.\n---\n# Home\n\nBody.")
    writeFixtureFile(dir, "content" / "api" / "overview.md",
      "---\norder: 1\ndescription: The API.\n---\n# Overview\n\nBody.")
    writeFixtureFile(dir, "content" / "guide" / "intro.md",
      "---\norder: 1\ndescription: The guide.\n---\n# Intro\n\nBody.")

  proc labelConfig(): DocsConfig =
    result = docsConfig()
    result.baseUrl = "https://docs.example.test"
    result.emitLlmsTxt = true
    result.expandAllNavSections = true

  suite "section labels -- a real build (C-target)":
    test "buildSite shows a listed section's label in the sidebar, the breadcrumbs and llms.txt":
      withFixtureDir:
        writeLabelFixture(fixtureDir)
        var cfg = labelConfig()
        cfg.sectionLabels = {"api": "API Reference"}.toTable
        let outDir = fixtureDir / "out"
        check buildSite(outDir = outDir, contentDir = fixtureDir / "content", cfg = cfg) > 0

        let apiPage = readFile(outDir / "api" / "overview" / "index.html")
        check apiPage.contains("aria-expanded=\"true\">API Reference</button>")
        # No `api/index.md`: the section crumb is the label as plain text.
        check apiPage.contains("<li class=\"docs-nav-breadcrumb\"><span>API Reference</span></li>")
        check not apiPage.contains(">Api<")
        # The unlisted section keeps its humanized key, in both places.
        check apiPage.contains("aria-expanded=\"true\">Guide</button>")
        check readFile(outDir / "guide" / "intro" / "index.html").contains(
          "<li class=\"docs-nav-breadcrumb\"><span>Guide</span></li>")

        let llms = readFile(outDir / "llms.txt")
        check llms.contains("## API Reference\n")
        check llms.contains("## Guide\n")
        check not llms.contains("## Api\n")

    test "the same build without labels shows the humanized key (control for the fixture)":
      withFixtureDir:
        writeLabelFixture(fixtureDir)
        let outDir = fixtureDir / "out"
        check buildSite(outDir = outDir, contentDir = fixtureDir / "content",
                        cfg = labelConfig()) > 0
        let apiPage = readFile(outDir / "api" / "overview" / "index.html")
        check apiPage.contains("aria-expanded=\"true\">Api</button>")
        check apiPage.contains("<li class=\"docs-nav-breadcrumb\"><span>Api</span></li>")
        check readFile(outDir / "llms.txt").contains("## Api\n")
