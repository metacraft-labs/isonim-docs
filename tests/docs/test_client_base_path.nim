## Tier 2 (JS-target) suite for `src/client_base_path.nim`: the pass the
## browser clients run over every tree they render under a base path, and
## the base path a static page names on `<html>`.
##
## The pass must treat a rendered tree exactly as `applyBasePathHtml` treats
## a page's HTML: every root-relative `href`, `src` and
## `data-search-index-url` gains the base path, while absolute,
## protocol-relative, fragment and relative URLs, and every URL of an
## element marked as a host link, stay as written. Each case is checked
## against the string pass itself, so the two cannot drift apart.
##
## `nim js -r` runs under Node.js, which has no DOM. `isonim/testing/
## mock_dom`'s document would do, but the pass reads attributes through the
## DOM's own `getAttribute`, so this suite installs the same minimal shim the
## other browser-mount suites use, cut down to what the pass touches.

when not defined(js):
  {.error: "test_client_base_path requires the JS backend: nim js -r tests/docs/test_client_base_path.nim".}

{.emit: """
(function() {
  if (typeof document !== 'undefined') return;
  function ElementNode(tag) {
    this.nodeType = 1;
    this.tagName = tag.toUpperCase();
    this.childNodes = [];
    this.attributes = {};
  }
  ElementNode.prototype.appendChild = function(c) { this.childNodes.push(c); return c; };
  ElementNode.prototype.setAttribute = function(n, v) { this.attributes[n] = String(v); };
  ElementNode.prototype.getAttribute = function(n) {
    return (n in this.attributes) ? this.attributes[n] : null;
  };
  var html = new ElementNode('html');
  var g = (typeof globalThis !== 'undefined') ? globalThis : global;
  g.document = {
    nodeType: 9,
    documentElement: html,
    createElement: function(tag) { return new ElementNode(tag); }
  };
})();
""".}

import std/unittest
import isonim/web/dom_api
import ../../src/core/base_path
import ../../src/client_base_path

proc newEl(tag: cstring): Element {.importcpp: "document.createElement(#)".}
proc add(parent, child: Element) {.importcpp: "#.appendChild(#)".}
proc setAttr(el: Element; name, value: cstring) {.importcpp: "#.setAttribute(#, #)".}
proc attr(el: Element; name: cstring): cstring {.importcpp: "(#.getAttribute(#) || '')".}
proc htmlElement(): Element {.importcpp: "(document.documentElement)".}

proc anchor(href: string; host = false): Element =
  result = newEl("a")
  setAttr(result, "href", cstring(href))
  if host: setAttr(result, cstring(hostLinkAttr), "")

suite "the clients' base-path pass over a rendered tree":
  let urls = ["/guide/x/", "/", "https://x.com/y", "//cdn/y", "#anchor", "relative/y", ""]

  test "every root-relative URL gains the base path, as the string pass gives it":
    let root = newEl("div")
    var anchors: seq[Element]
    for u in urls:
      let a = anchor(u)
      add(root, a)
      anchors.add a
    let img = newEl("img")
    setAttr(img, "src", "/assets/i.png")
    add(root, img)
    let overlay = newEl("div")
    setAttr(overlay, "data-search-index-url", "/search-index.abc.json")
    add(anchors[0], overlay) # nested: the pass walks the whole tree
    applyBasePathToTree(Node(root), "/docs")
    for i, u in urls:
      let viaHtml = applyBasePathHtml("<a href=\"" & u & "\">", "/docs")
      check "<a href=\"" & $attr(anchors[i], "href") & "\">" == viaHtml
    check $attr(anchors[0], "href") == "/docs/guide/x/"
    check $attr(anchors[1], "href") == "/docs/"
    check $attr(img, "src") == "/docs/assets/i.png"
    check $attr(overlay, "data-search-index-url") == "/docs/search-index.abc.json"

  test "a host link keeps its URL":
    let root = newEl("div")
    let host = anchor("/pricing/", host = true)
    let own = anchor("/pricing/")
    add(root, host)
    add(root, own)
    applyBasePathToTree(Node(root), "/docs")
    check $attr(host, "href") == "/pricing/"
    check $attr(own, "href") == "/docs/pricing/"

  test "negative control: an empty base path leaves the tree as it is":
    let root = newEl("div")
    let a = anchor("/guide/x/")
    add(root, a)
    applyBasePathToTree(Node(root), "")
    check $attr(a, "href") == "/guide/x/"

suite "the base path a static page names":
  test "a root-hosted page names none":
    check pageBasePath() == ""

  test "a page built under a base path names it on <html>, normalized":
    setAttr(htmlElement(), cstring(basePathAttr), "/docs")
    check pageBasePath() == "/docs"
    setAttr(htmlElement(), cstring(basePathAttr), "docs/")
    check pageBasePath() == "/docs"
