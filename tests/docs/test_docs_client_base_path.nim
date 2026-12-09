## Tier 3 (JS browser mount) suite for the static client (`src/docs_client.nim`)
## under a base path -- JS-target only.
##
## A static site built with `DocsConfig.basePath` (e.g. `/docs`) is served at
## `<base>/<route>/`, and the build prefixes every link of its pages. The
## static client is compiled without the site's configuration and ranks an
## index of routes the site builds from its own content, so it learns the
## base path from the page: the build names it on the `<html>` element
## (`data-docs-base-path`). The links of the results it renders, and the
## address Enter opens, must then be `<base>/<route>/`, as the server-rendered
## links are. See "Route Identity and Page URLs" in
## specs/features/routing-and-state-management.org.
##
## The base path is chosen at compile time (`-d:clientNavBase=/docs`), so the
## `Justfile` runs the same assertions twice: under `/docs`, and with no base
## path as the negative control, where the page carries no such attribute and
## every address is the bare `/<route>/`.
##
## `nim js -r` runs under Node.js, which has no DOM. The shim is
## `test_docs_client_static_mount.nim`'s, with a `window.location` so the
## address Enter opens can be read, and an `innerHTML` setter so the results
## can be re-rendered for a second query.

when not defined(js):
  {.error: "test_docs_client_base_path requires JS backend: nim js -r tests/docs/test_docs_client_base_path.nim".}

{.emit: """
(function() {
  if (typeof document !== 'undefined') return;
  var nodeIdCounter = 0;
  function TextNode(text) {
    this._id = ++nodeIdCounter;
    this.nodeType = 3;
    this.nodeName = '#text';
    this.data = text;
    this.textContent = text;
    this.parentNode = null;
    this.firstChild = null;
    this.nextSibling = null;
    this.childNodes = [];
  }
  function ElementNode(tag) {
    this._id = ++nodeIdCounter;
    this.nodeType = 1;
    this.nodeName = tag.toUpperCase();
    this.tagName = tag.toUpperCase();
    this.localName = tag.toLowerCase();
    this.parentNode = null;
    this.firstChild = null;
    this.nextSibling = null;
    this.childNodes = [];
    this.attributes = {};
    this.className = '';
    this._eventListeners = {};
    this.value = '';
  }
  function updateSiblings(node) {
    var children = node.childNodes;
    node.firstChild = children.length > 0 ? children[0] : null;
    for (var i = 0; i < children.length; i++) {
      children[i].nextSibling = (i + 1 < children.length) ? children[i + 1] : null;
      children[i].parentNode = node;
    }
  }
  Object.defineProperty(ElementNode.prototype, 'textContent', {
    get: function() {
      var r = '';
      for (var i = 0; i < this.childNodes.length; i++) {
        var c = this.childNodes[i];
        r += (c.nodeType === 3) ? c.data : c.textContent;
      }
      return r;
    },
    set: function(val) {
      this.childNodes = [];
      if (val !== '' && val != null) {
        var t = new TextNode(String(val));
        t.parentNode = this;
        this.childNodes.push(t);
      }
      updateSiblings(this);
    }
  });
  ElementNode.prototype.appendChild = function(child) {
    if (child.parentNode) child.parentNode.removeChild(child);
    child.parentNode = this;
    this.childNodes.push(child);
    updateSiblings(this);
    return child;
  };
  ElementNode.prototype.removeChild = function(child) {
    var idx = this.childNodes.indexOf(child);
    if (idx >= 0) {
      this.childNodes.splice(idx, 1);
      child.parentNode = null;
      child.nextSibling = null;
    }
    updateSiblings(this);
    return child;
  };
  ElementNode.prototype.setAttribute = function(name, value) {
    this.attributes[name] = String(value);
    if (name === 'class') this.className = String(value);
    if (name === 'id') elementsById[String(value)] = this;
  };
  ElementNode.prototype.removeAttribute = function(name) {
    delete this.attributes[name];
  };
  ElementNode.prototype.getAttribute = function(name) {
    return (name in this.attributes) ? this.attributes[name] : null;
  };
  ElementNode.prototype.addEventListener = function(ev, fn) {
    if (!this._eventListeners[ev]) this._eventListeners[ev] = [];
    this._eventListeners[ev].push(fn);
  };
  ElementNode.prototype.focus = function() { doc.activeElement = this; };
  // `WebRenderer.clearChildren` empties an element through `innerHTML = ""`,
  // so the search box can re-render its results more than once.
  Object.defineProperty(ElementNode.prototype, 'innerHTML', {
    get: function() { return ''; },
    set: function(val) {
      for (var i = 0; i < this.childNodes.length; i++) this.childNodes[i].parentNode = null;
      this.childNodes = [];
      updateSiblings(this);
    }
  });
  ElementNode.prototype.dispatchEvent = function(ev) {
    ev.target = this;
    ev.currentTarget = this;
    ev.preventDefault = ev.preventDefault || function() {};
    var hs = (this._eventListeners[ev.type] || []).slice();
    for (var i = 0; i < hs.length; i++) hs[i](ev);
    return true;
  };

  var docElement = new ElementNode('html');
  var body = new ElementNode('body');
  docElement.appendChild(body);
  var elementsById = {};
  var doc = {
    nodeType: 9,
    createElement: function(tag) { return new ElementNode(tag); },
    createTextNode: function(text) { return new TextNode(String(text)); },
    getElementById: function(id) { return elementsById[id] || null; },
    body: body,
    documentElement: docElement,
    activeElement: null,
    _listeners: {},
    addEventListener: function(ev, fn) {
      if (!this._listeners[ev]) this._listeners[ev] = [];
      this._listeners[ev].push(fn);
    }
  };
  var lastClip = '';
  var nav = {
    clipboard: {
      writeText: function(t) { lastClip = t; return { catch: function() {} }; }
    }
  };
  var store = {};
  var ls = {
    getItem: function(k) { return (k in store) ? store[k] : null; },
    setItem: function(k, v) { store[k] = String(v); }
  };
  var g = (typeof globalThis !== 'undefined') ? globalThis : global;
  g.document = doc;
  g.window = { document: doc, location: { href: '' },
               matchMedia: function() { return { matches: false }; } };
  g.localStorage = ls;
  Object.defineProperty(g, 'navigator', { value: nav, configurable: true, writable: true });
  g.__lastClip = function() { return lastClip; };
})();
""".}

import std/unittest
import isonim/web/dom_api
import isonim/web/web_renderer
import ../../src/core/search_vm
import ../../src/components/search_view
import ../../src/docs_client

const clientNavBase {.strdefine.} = ""
  ## The base path this run's page is served under: `/docs`, or empty for
  ## the negative control (root hosting).

proc address(url: string): string =
  ## The address a page URL (`/guide/intro/`) is served at in this run.
  clientNavBase & url

proc setAttr(el: Element; name, value: cstring) {.importcpp: "#.setAttribute(#, #)".}
proc getAttr(el: Element; name: cstring): cstring {.importcpp: "(#.getAttribute(#) || '')".}
proc setInputValue(el: Element; v: cstring) {.importcpp: "#.value = #".}
proc fireInput(el: Element) {.importcpp: "#.dispatchEvent({type: 'input'})".}
proc fireKey(el: Element; key: cstring) {.importcpp: "#.dispatchEvent({type: 'keydown', key: #})".}
proc locationHref(): cstring {.importcpp: "(window.location.href)".}
proc htmlElement(): Element {.importcpp: "(document.documentElement)".}

suite "static client keeps the base path (Tier 3, JS-target, base '" & clientNavBase & "')":
  test "result links and Enter name <base>/<route>/":
    # The page as a build under this base path serves it: the base path on
    # `<html>` (only when there is one), and the search box.
    if clientNavBase.len > 0:
      setAttr(htmlElement(), "data-docs-base-path", cstring(clientNavBase))
    let r = WebRenderer()
    r.appendChild(Node(documentBody(document)),
      renderSearchBox[WebRenderer, Node](r, newSearchViewModel()))
    # The index a site's client builds from its own content: routes.
    let index = SearchIndex(entries: @[
      SearchEntry(routePath: "/guide/intro", title: "Intro Guide", section: "guide"),
      SearchEntry(routePath: "/", title: "Welcome", section: "")])
    mountStaticDocsClient(index)
    let inputEl = getElementById(document, cstring(searchInputId))
    let wrapper = getElementById(document, cstring(searchResultsWrapperId))
    setInputValue(inputEl, "intro")
    fireInput(inputEl)
    let links = findAllElementsByClass(Node(wrapper), cstring(searchResultLinkClass))
    require links.len == 1
    check $getAttr(links[0], "href") == address("/guide/intro/")
    fireKey(inputEl, "Enter")
    check $locationHref() == address("/guide/intro/")

    # The root page's address is the base path followed by "/".
    setInputValue(inputEl, "welcome")
    fireInput(inputEl)
    let homeLinks = findAllElementsByClass(Node(wrapper), cstring(searchResultLinkClass))
    require homeLinks.len == 1
    check $getAttr(homeLinks[0], "href") == address("/")
    fireKey(inputEl, "Enter")
    check $locationHref() == address("/")
