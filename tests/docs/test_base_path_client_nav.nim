## Tier 3 (JS browser mount) suite for client navigation under a base path --
## JS-target only.
##
## A site hosted below the domain root (`DocsConfig.basePath`, e.g. `/docs`)
## is served at `<base>/<route>/`, and every link its server-rendered pages
## carry has the base path in front (`core/base_path`). The SPA client
## (`src/main_web.nim`) must keep to the same addresses: it resolves the page
## the reader is at from `<base>/<route>/`, renders its links with the base
## path, records `<base>/<route>/` with `history.pushState` on a soft
## navigation, resolves the address `popstate` returns to, and opens
## `<base>/<route>/` when Enter is pressed in the inline search box. The
## search overlay ranks the serialized index, whose `routePath`s the build
## already wrote with the base path, so Enter there opens that address as it
## is, without a second base path. See "Route Identity and Page URLs" in
## specs/features/routing-and-state-management.org.
##
## The base path is chosen at compile time (`-d:clientNavBase=/docs`), so the
## same assertions run twice from the `Justfile`: once under `/docs`, and once
## with no base path as the negative control, where every address is the bare
## `/<route>/`. The navigation state of `main_web` lives for the page, so each
## run mounts once and the tests below run in order against that one mount.
##
## `nim js -r` runs under Node.js, which has no DOM. The shim below is
## `test_soft_nav_browser_mount.nim`'s (a minimal DOM with `window.location`,
## `window.history` and `popstate`), extended with what the search box and
## the overlay touch: `.value`, `.focus()`, `document.addEventListener` for
## the overlay's shortcut, `window.location.href` for Enter, and a `fetch`
## stub that answers the overlay's index request with the index the test
## installs. MOCK POLICY: the stub stands in for the network only, because a
## Node test has none; the mount, the router, the ViewModels and the
## serialized index are the real ones.

when not defined(js):
  {.error: "test_base_path_client_nav must be compiled with the JS backend: nim js -r tests/docs/test_base_path_client_nav.nim".}

{.emit: """
// ---- Minimal DOM shim for Node.js (same idiom as isonim/tests/test_web.nim) ----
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
  TextNode.prototype.remove = function() {
    if (this.parentNode) this.parentNode.removeChild(this);
  };
  TextNode.prototype.cloneNode = function(deep) {
    return new TextNode(this.data);
  };

  function ElementNode(tag) {
    this._id = ++nodeIdCounter;
    this.nodeType = 1;
    this.nodeName = tag.toUpperCase();
    this.tagName = tag.toUpperCase();
    this.localName = tag.toLowerCase();
    this.data = null;
    this.parentNode = null;
    this.firstChild = null;
    this.nextSibling = null;
    this.childNodes = [];
    this.attributes = {};
    this.className = '';
    this.style = {
      _props: {},
      setProperty: function(k, v) { this._props[k] = v; },
      removeProperty: function(k) { delete this._props[k]; },
      cssText: ''
    };
    this._eventListeners = {};
    this.disabled = false;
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

  function setTextContent(node, val) {
    for (var i = 0; i < node.childNodes.length; i++) {
      node.childNodes[i].parentNode = null;
    }
    node.childNodes = [];
    if (val !== '' && val != null) {
      var t = new TextNode(String(val));
      t.parentNode = node;
      node.childNodes.push(t);
    }
    updateSiblings(node);
  }

  Object.defineProperty(ElementNode.prototype, 'textContent', {
    get: function() {
      var result = '';
      for (var i = 0; i < this.childNodes.length; i++) {
        var c = this.childNodes[i];
        if (c.nodeType === 3) result += c.data;
        else result += c.textContent;
      }
      return result;
    },
    set: function(val) {
      setTextContent(this, val);
    }
  });

  Object.defineProperty(TextNode.prototype, 'textContent', {
    get: function() { return this.data; },
    set: function(val) { this.data = String(val); }
  });

  ElementNode.prototype.appendChild = function(child) {
    if (child.parentNode) child.parentNode.removeChild(child);
    if (child.nodeType === 11) {
      var kids = child.childNodes.slice();
      for (var i = 0; i < kids.length; i++) {
        this.appendChild(kids[i]);
      }
      child.childNodes = [];
      updateSiblings(child);
      return child;
    }
    child.parentNode = this;
    this.childNodes.push(child);
    updateSiblings(this);
    return child;
  };

  ElementNode.prototype.insertBefore = function(newNode, refNode) {
    if (newNode.parentNode) newNode.parentNode.removeChild(newNode);
    if (refNode == null) {
      return this.appendChild(newNode);
    }
    if (newNode.nodeType === 11) {
      var kids = newNode.childNodes.slice();
      for (var i = 0; i < kids.length; i++) {
        this.insertBefore(kids[i], refNode);
      }
      newNode.childNodes = [];
      updateSiblings(newNode);
      return newNode;
    }
    var idx = this.childNodes.indexOf(refNode);
    if (idx >= 0) {
      newNode.parentNode = this;
      this.childNodes.splice(idx, 0, newNode);
    } else {
      return this.appendChild(newNode);
    }
    updateSiblings(this);
    return newNode;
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

  ElementNode.prototype.replaceChild = function(newChild, oldChild) {
    var idx = this.childNodes.indexOf(oldChild);
    if (idx >= 0) {
      if (newChild.parentNode) newChild.parentNode.removeChild(newChild);
      oldChild.parentNode = null;
      oldChild.nextSibling = null;
      newChild.parentNode = this;
      this.childNodes[idx] = newChild;
    }
    updateSiblings(this);
    return oldChild;
  };

  ElementNode.prototype.remove = function() {
    if (this.parentNode) this.parentNode.removeChild(this);
  };

  ElementNode.prototype.cloneNode = function(deep) {
    var clone = new ElementNode(this.localName);
    clone.className = this.className;
    var attrKeys = Object.keys(this.attributes);
    for (var i = 0; i < attrKeys.length; i++) {
      clone.attributes[attrKeys[i]] = this.attributes[attrKeys[i]];
    }
    if (deep) {
      for (var j = 0; j < this.childNodes.length; j++) {
        clone.appendChild(this.childNodes[j].cloneNode(true));
      }
    }
    return clone;
  };

  ElementNode.prototype.setAttribute = function(name, value) {
    this.attributes[name] = value;
  };

  ElementNode.prototype.removeAttribute = function(name) {
    delete this.attributes[name];
  };

  ElementNode.prototype.getAttribute = function(name) {
    return (name in this.attributes) ? this.attributes[name] : null;
  };

  ElementNode.prototype.hasAttribute = function(name) {
    return name in this.attributes;
  };

  ElementNode.prototype.addEventListener = function(event, handler) {
    if (!this._eventListeners[event]) this._eventListeners[event] = [];
    this._eventListeners[event].push(handler);
  };

  ElementNode.prototype.removeEventListener = function(event, handler) {
    if (!this._eventListeners[event]) return;
    var idx = this._eventListeners[event].indexOf(handler);
    if (idx >= 0) this._eventListeners[event].splice(idx, 1);
  };

  ElementNode.prototype.dispatchEvent = function(ev) {
    ev.target = this;
    ev.currentTarget = this;
    var handlers = (this._eventListeners[ev.type] || []).slice();
    for (var i = 0; i < handlers.length; i++) { handlers[i](ev); }
    return true;
  };

  ElementNode.prototype.focus = function() { doc.activeElement = this; };

  Object.defineProperty(ElementNode.prototype, 'innerHTML', {
    get: function() { return this._innerHTMLValue || ''; },
    set: function(val) {
      for (var i = 0; i < this.childNodes.length; i++) {
        this.childNodes[i].parentNode = null;
      }
      this.childNodes = [];
      updateSiblings(this);
      this._innerHTMLValue = val;
    }
  });

  function DocumentFragment() {
    this._id = ++nodeIdCounter;
    this.nodeType = 11;
    this.nodeName = '#document-fragment';
    this.parentNode = null;
    this.firstChild = null;
    this.nextSibling = null;
    this.childNodes = [];
  }
  DocumentFragment.prototype.appendChild = ElementNode.prototype.appendChild;
  DocumentFragment.prototype.insertBefore = ElementNode.prototype.insertBefore;
  DocumentFragment.prototype.removeChild = ElementNode.prototype.removeChild;
  DocumentFragment.prototype.replaceChild = ElementNode.prototype.replaceChild;

  function TemplateElement() {
    ElementNode.call(this, 'template');
    this.content = new DocumentFragment();
  }
  TemplateElement.prototype = Object.create(ElementNode.prototype);
  TemplateElement.prototype.constructor = TemplateElement;

  var docElement = new ElementNode('html');
  var body = new ElementNode('body');
  docElement.appendChild(body);

  var elementsById = {};

  var doc = {
    nodeType: 9,
    createElement: function(tag) {
      if (tag === 'template') return new TemplateElement();
      return new ElementNode(tag);
    },
    createTextNode: function(text) {
      return new TextNode(String(text));
    },
    createDocumentFragment: function() {
      return new DocumentFragment();
    },
    getElementById: function(id) {
      if (elementsById[id]) return elementsById[id];
      var el = new ElementNode('div');
      el.setAttribute('id', id);
      body.appendChild(el);
      elementsById[id] = el;
      return el;
    },
    body: body,
    documentElement: docElement,
    activeElement: null,
    _listeners: {},
    addEventListener: function(type, handler) {
      if (!this._listeners[type]) this._listeners[type] = [];
      this._listeners[type].push(handler);
    },
    dispatchEvent: function(ev) {
      var hs = (this._listeners[ev.type] || []).slice();
      for (var i = 0; i < hs.length; i++) hs[i](ev);
      return true;
    }
  };

  // ---- the search overlay's index fetch: answered in-line with the index
  // the test installs (`__docsIndexJson`), recording every URL fetched ----
  function SyncThenable(v) { this._v = v; }
  SyncThenable.prototype.then = function(cb) {
    var r = cb(this._v);
    if (r && typeof r.then === 'function') return r;
    return new SyncThenable(r);
  };
  SyncThenable.prototype.catch = function() { return this; };
  var fetchedUrls = [];
  var fetchStub = function(url) {
    fetchedUrls.push(String(url));
    return new SyncThenable({ text: function() { return globalThis.__docsIndexJson || ''; } });
  };
  globalThis.__docsFetchedUrls = function() { return fetchedUrls.join(' '); };

  // ---- window/location/history shim for soft-nav ----
  var windowEventListeners = {};
  var historyStack = ['/'];
  var historyIndex = 0;

  function dispatchPopState() {
    var handlers = (windowEventListeners['popstate'] || []).slice();
    for (var i = 0; i < handlers.length; i++) { handlers[i]({type: 'popstate'}); }
  }

  var win = {
    document: doc,
    location: { pathname: '/', href: '' },
    scrollX: 0,
    scrollY: 0,
    scrollTo: function(x, y) { win.scrollX = x; win.scrollY = y; },
    history: {
      pushState: function(state, title, url) {
        historyStack = historyStack.slice(0, historyIndex + 1);
        historyStack.push(url);
        historyIndex = historyStack.length - 1;
        win.location.pathname = url;
      },
      replaceState: function(state, title, url) {
        historyStack[historyIndex] = url;
        win.location.pathname = url;
      },
      back: function() {
        if (historyIndex > 0) {
          historyIndex -= 1;
          win.location.pathname = historyStack[historyIndex];
          dispatchPopState();
        }
      },
      forward: function() {
        if (historyIndex < historyStack.length - 1) {
          historyIndex += 1;
          win.location.pathname = historyStack[historyIndex];
          dispatchPopState();
        }
      }
    },
    addEventListener: function(type, handler) {
      if (!windowEventListeners[type]) windowEventListeners[type] = [];
      windowEventListeners[type].push(handler);
    },
    removeEventListener: function(type, handler) {
      if (!windowEventListeners[type]) return;
      var idx = windowEventListeners[type].indexOf(handler);
      if (idx >= 0) windowEventListeners[type].splice(idx, 1);
    }
  };

  // The address the reader opened: resets the history to one entry.
  globalThis.__docsStartAt = function(p) {
    historyStack = [p]; historyIndex = 0; win.location.pathname = p;
  };

  if (typeof globalThis !== 'undefined') {
    globalThis.document = doc;
    globalThis.window = win;
    globalThis.fetch = fetchStub;
  } else if (typeof global !== 'undefined') {
    global.document = doc;
    global.window = win;
  }
})();
""".}

import std/[unittest, strutils]
import isonim/web/dom_api
import ../../src/core/config
import ../../src/core/base_path
import ../../src/core/search_vm
import ../../src/components/search_view
import ../../src/main_web

const clientNavBase {.strdefine.} = ""
  ## The base path this run mounts under: `/docs`, or empty for the negative
  ## control (root hosting).

proc address(url: string): string =
  ## The address a page URL (`/guide/alpha/`) is served at in this run.
  clientNavBase & url

proc tagOf(n: Node): string =
  var t: cstring
  {.emit: [t, " = ", n, ".tagName;"].}
  ($t).toLowerAscii

proc hasAttr(n: Node; name: cstring): bool {.importcpp: "#.hasAttribute(#)".}

proc attrOf(n: Node; name: cstring): string =
  if hasAttr(n, name):
    var v: cstring
    {.emit: [v, " = ", n, ".getAttribute(", name, ");"].}
    $v
  else: ""

proc findAll(root: Node; matches: proc(n: Node): bool): seq[Element] =
  if root.isNodeNil: return
  if root.nodeType == 1 and matches(root):
    result.add Element(root)
  for c in root.childNodes:
    result.add findAll(c, matches)

proc anchorsWithHref(root: Node; href: string): seq[Element] =
  findAll(root, proc(n: Node): bool = tagOf(n) == "a" and attrOf(n, "href") == href)

proc byClass(root: Node; cls: string): seq[Element] =
  findAll(root, proc(n: Node): bool = attrOf(n, "class") == cls)

proc anchorHrefs(root: Node): seq[string] =
  for a in findAll(root, proc(n: Node): bool = tagOf(n) == "a"):
    result.add attrOf(Node(a), "href")

proc pageTitle(rootEl: Element): string =
  ## The mounted page's title: the first text of the frame's header (the
  ## frame's first child is the skip link), as `test_soft_nav_browser_mount`
  ## reads it.
  let header = Node(rootEl).firstChild.firstChild.nextSibling
  $header.firstChild.textContent

proc startAt(path: cstring) {.importcpp: "__docsStartAt(#)".}
proc setIndexJson(json: cstring) {.importcpp: "globalThis.__docsIndexJson = #".}
proc fetchedUrls(): cstring {.importcpp: "__docsFetchedUrls()".}
proc windowPathnameNow(): string =
  var p: cstring
  {.emit: [p, " = window.location.pathname;"].}
  $p
proc locationHref(): cstring {.importcpp: "(window.location.href)".}
proc historyBack() {.importcpp: "window.history.back()".}
proc historyForward() {.importcpp: "window.history.forward()".}
proc dispatchClickEvent(e: Element) {.importcpp:
  "#.dispatchEvent({type: 'click', button: 0, preventDefault: function(){}})".}
proc setValue(e: Element; v: cstring) {.importcpp: "#.value = #".}
proc dispatchInputEvent(e: Element) {.importcpp: "#.dispatchEvent({type: 'input'})".}
proc dispatchKeydown(e: Element; key: cstring) {.importcpp:
  "#.dispatchEvent({type: 'keydown', key: #, metaKey: false, ctrlKey: false, shiftKey: false, preventDefault: function(){}})".}
proc dispatchDocCmdK() {.importcpp:
  "document.dispatchEvent({type: 'keydown', key: 'k', metaKey: true, ctrlKey: false, shiftKey: false, preventDefault: function(){}})".}

let rootEl = document.getElementById("isonim-docs-base-path-nav-root")
let indexTitle = mountedMarkdownPage("index.md").title
let alphaTitle = mountedMarkdownPage("guide/alpha.md").title
let betaTitle = mountedMarkdownPage("guide/beta.md").title

proc pageLink(rootEl: Element; url: string): Element =
  ## The mounted tree's link to the page at `url`: the one at its address
  ## under this run's base path, else the bare `url`, so a client that
  ## dropped the base path from its links still gets its navigation tested
  ## (and its address checked) by the test after the one that checks links.
  var found = anchorsWithHref(Node(rootEl), address(url))
  if found.len == 0: found = anchorsWithHref(Node(rootEl), url)
  if found.len > 0: found[0] else: nil

suite "client navigation keeps the base path (Tier 3, JS-target, base '" & clientNavBase & "')":
  # `check` rather than `require` throughout, with the steps that need an
  # element guarded, so every path reports on its own when one is broken.
  test "mounting at <base>/ resolves the root page, and its links carry the base path":
    startAt(cstring(address("/")))
    var cfg = docsConfig()
    cfg.basePath = clientNavBase
    discard hydrateRouteApp(rootEl, windowPathnameNow(), cfg = cfg)
    check pageTitle(rootEl) == indexTitle
    check anchorsWithHref(Node(rootEl), address("/guide/alpha/")).len > 0
    # No page link of the mounted tree is left without the base path.
    for href in anchorHrefs(Node(rootEl)):
      if href.startsWith("/"):
        check href.startsWith(address("/"))

  test "a soft-nav click records <base>/<route>/, and back/forward resolve those addresses":
    let alpha = pageLink(rootEl, "/guide/alpha/")
    check not Node(alpha).isNodeNil
    if not Node(alpha).isNodeNil:
      dispatchClickEvent(alpha)
      check windowPathnameNow() == address("/guide/alpha/")
      check pageTitle(rootEl) == alphaTitle
    # The tree the swap rendered carries the base path too.
    check anchorsWithHref(Node(rootEl), address("/guide/beta/")).len > 0
    let beta = pageLink(rootEl, "/guide/beta/")
    check not Node(beta).isNodeNil
    if not Node(beta).isNodeNil:
      dispatchClickEvent(beta)
      check windowPathnameNow() == address("/guide/beta/")
      check pageTitle(rootEl) == betaTitle

    historyBack()
    check windowPathnameNow() == address("/guide/alpha/")
    check pageTitle(rootEl) == alphaTitle
    historyBack()
    check windowPathnameNow() == address("/")
    check pageTitle(rootEl) == indexTitle
    historyForward()
    check windowPathnameNow() == address("/guide/alpha/")
    check pageTitle(rootEl) == alphaTitle

  test "Enter in the inline search box opens <base>/<route>/":
    let inputs = byClass(Node(rootEl), searchInputClass)
    check inputs.len == 1
    if inputs.len == 1:
      setValue(inputs[0], "beta")
      dispatchInputEvent(inputs[0])
      let links = byClass(Node(rootEl), searchResultLinkClass)
      check links.len > 0
      if links.len > 0:
        check attrOf(Node(links[0]), "href") == address("/guide/beta/")
      dispatchKeydown(inputs[0], "Enter")
      check $locationHref() == address("/guide/beta/")

  test "the overlay opens the serialized index's address as it is, without a second base path":
    # The index exactly as a build under this base path writes it.
    let index = SearchIndex(entries: @[SearchEntry(routePath: "/guide/beta",
      title: "Beta Guide", section: "guide", summary: "The second fixture page.")])
    setIndexJson(cstring(applyBasePathSearchIndex(searchIndexToJson(index), clientNavBase)))
    dispatchDocCmdK()
    let inputs = byClass(Node(rootEl), searchOverlayInputClass)
    let overlays = byClass(Node(rootEl), searchOverlayClass)
    check inputs.len == 1
    check overlays.len == 1
    if inputs.len == 1 and overlays.len == 1:
      setValue(inputs[0], "beta")
      dispatchInputEvent(inputs[0])
      let links = byClass(Node(overlays[0]), searchResultLinkClass)
      check links.len > 0
      if links.len > 0:
        check attrOf(Node(links[0]), "href") == address("/guide/beta/")
      dispatchKeydown(inputs[0], "Enter")
      check $locationHref() == address("/guide/beta/")

  test "the overlay fetches the index from under the base path":
    # Every overlay mounted so far opened on the shortcut above; each fetched
    # the index from the URL its tree carries.
    check ($fetchedUrls()).len > 0
    for url in ($fetchedUrls()).splitWhitespace:
      check url.startsWith(address("/"))
