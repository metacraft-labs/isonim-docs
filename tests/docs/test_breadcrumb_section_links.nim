## Breadcrumb section crumbs link only to a page that exists -- dual-target
## (`nim c -r` and `nim js -r`).
##
## A section crumb links to the section's index page when the section has
## one, and is plain text (a `<span>`, no link) when it has none, in the
## ViewModel, the SSR string renderer and the MockRenderer tree renderer.
## See specs/features/multi-page-nested-navigation.org, "Breadcrumbs".
##
## The renderer side uses `MockRenderer`, the framework's own tree backend
## the browser renderer shares its code with; the SSR side is the real
## string renderer. The page lists are plain data, as the ViewModel is pure.

import std/[unittest, strutils]
import isonim/testing/mock_dom
import ../../src/core/navigation_vm
import ../../src/components/navigation_view
import ./helpers/mock_tree

let withoutIndex = @[
  NavPage(routePath: "/", title: "Welcome", section: "", order: 0, slug: "index"),
  NavPage(routePath: "/guide/dsl", title: "The ui DSL", section: "guide", order: 1, slug: "dsl"),
]
let withIndex = withoutIndex & @[
  NavPage(routePath: "/guide", title: "Guide Overview", section: "guide", order: 0, slug: "index"),
]

suite "breadcrumb section crumb -- links only to an existing index page":
  test "ViewModel: a section without an index page gets a crumb with no route":
    let crumbs = buildBreadcrumbs(withoutIndex, "/guide/dsl")
    check crumbs.len == 3
    check crumbs[1] == Breadcrumb(title: "Guide", routePath: "", isCurrent: false)
    check crumbs[2] == Breadcrumb(title: "The ui DSL", routePath: "/guide/dsl", isCurrent: true)

  test "ViewModel: a section with an index page links to it (control)":
    let crumbs = buildBreadcrumbs(withIndex, "/guide/dsl")
    check crumbs[1] == Breadcrumb(title: "Guide", routePath: "/guide", isCurrent: false)

  test "SSR string: the section crumb without an index page is a span with no href":
    let html = renderBreadcrumbsHtml(buildBreadcrumbs(withoutIndex, "/guide/dsl"))
    check html.contains("<li class=\"docs-nav-breadcrumb\"><span>Guide</span></li>")
    check not html.contains("href=\"/guide\"")
    check not html.contains("href=\"/guide/\"")
    check html.contains("<a href=\"/\">Home</a>")
    let linked = renderBreadcrumbsHtml(buildBreadcrumbs(withIndex, "/guide/dsl"))
    check linked.contains("<a href=\"/guide/\">Guide</a>")

  test "MockRenderer tree: the section crumb without an index page is a span with no href":
    let r = MockRenderer()
    let root = renderNavigation[MockRenderer, MockNode](r,
      buildNavigationViewModel(withoutIndex, "/guide/dsl"))
    let breadcrumbNav = findByTag(root, "nav")
    require breadcrumbNav != nil
    let links = findAllByTag(breadcrumbNav, "a")
    check links.len == 1
    check getAttribute(r, links[0], "href") == "/"
    let spans = findAllByTag(breadcrumbNav, "span")
    check spans.len == 2
    check textContent(spans[0]) == "Guide"
    check getAttribute(r, spans[0], "href") == ""
    check getAttribute(r, spans[0], "aria-current") == ""
    check getAttribute(r, spans[1], "aria-current") == "page"
