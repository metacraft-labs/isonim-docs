## A minimal DOM for Node.js that holds a page a static build wrote, for the
## JS suites that run a browser client over real server-rendered HTML
## (`tests/docs/test_hydration_over_built_site.nim`,
## `tests/docs/test_docs_client_over_built_site.nim`).
##
## `nim js -r` runs under Node.js, which has no DOM and no HTML parser. The
## other browser-mount suites stand in for the server's page with a tree the
## client's own renderer built, or mount into an empty element; neither
## shows what a client does to the HTML the build actually wrote. This shim
## parses that HTML. Its node model is the one of
## `test_base_path_client_nav.nim` (the same idiom as
## `isonim/tests/test_web.nim`), extended with:
##
## - an HTML parser (`parseInto`) for the markup the framework's renderers
##   emit: start and end tags, quoted, unquoted and bare attributes, void
##   elements, raw-text `<script>`/`<style>`, comments, a doctype and
##   character references. It is not a full HTML5 tree builder (no implied
##   end tags, no foster parenting): the build writes well-formed markup;
## - `innerHTML` that parses on write and serializes on read, as a browser's
##   does, so a renderer that compares or replaces raw HTML sees real nodes;
## - `getElementById` over the loaded page;
## - `window.location`/`history`/`popstate`, `scrollTo` and `location.href`
##   for the SPA client's navigation;
## - a `fetch` that serves the files of the built site from disk, so a URL
##   the client fetches answers with the file the build wrote there, or with
##   a 404 when the build wrote none. Every fetched URL is recorded.
##
## MOCK POLICY: the shim stands in for the browser (DOM, parser, history and
## the network to the static file server), because a Node test has none. The
## HTML it parses and the files it serves are a real `buildSite` output, and
## the clients, renderers and ViewModels it runs are the real ones.
##
## The JS side's entry points, on `globalThis`:
## - `__docsLoadPage(file)`: parses the page at `file` and installs it as
##   the document, returning its `<body>`;
## - `__docsParsePage(file)`: parses the page at `file` without installing
##   it, returning its `<body>`;
## - `__docsServeSite(dir, base)`: serves `dir` at `base` to `fetch`;
## - `__docsFetchedUrls()`: the URLs fetched so far, space-separated;
## - `__docsStartAt(address)`: resets the history to one entry at `address`.

const builtPageDomShim* = """
(function() {
  if (typeof document !== 'undefined') return;
  var fs = require('fs');

  var nodeIdCounter = 0;
  var VOID = {area:1, base:1, br:1, col:1, embed:1, hr:1, img:1, input:1,
              link:1, meta:1, source:1, track:1, wbr:1};
  var RAW_TEXT = {script:1, style:1};

  function TextNode(text) {
    this._id = ++nodeIdCounter;
    this.nodeType = 3;
    this.nodeName = '#text';
    this.data = text;
    this.parentNode = null;
    this.firstChild = null;
    this.nextSibling = null;
    this.childNodes = [];
  }
  Object.defineProperty(TextNode.prototype, 'textContent', {
    get: function() { return this.data; },
    set: function(val) { this.data = String(val); }
  });
  TextNode.prototype.remove = function() {
    if (this.parentNode) this.parentNode.removeChild(this);
  };
  TextNode.prototype.cloneNode = function() { return new TextNode(this.data); };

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
    this._attrOrder = [];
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

  function removeAllChildren(node) {
    for (var i = 0; i < node.childNodes.length; i++) {
      node.childNodes[i].parentNode = null;
      node.childNodes[i].nextSibling = null;
    }
    node.childNodes = [];
    updateSiblings(node);
  }

  Object.defineProperty(ElementNode.prototype, 'textContent', {
    get: function() {
      var result = '';
      for (var i = 0; i < this.childNodes.length; i++) {
        result += this.childNodes[i].textContent;
      }
      return result;
    },
    set: function(val) {
      removeAllChildren(this);
      if (val !== '' && val != null) this.appendChild(new TextNode(String(val)));
    }
  });

  ElementNode.prototype.appendChild = function(child) {
    if (child.parentNode) child.parentNode.removeChild(child);
    if (child.nodeType === 11) {
      var kids = child.childNodes.slice();
      for (var i = 0; i < kids.length; i++) this.appendChild(kids[i]);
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
    if (refNode == null) return this.appendChild(newNode);
    if (newNode.parentNode) newNode.parentNode.removeChild(newNode);
    if (newNode.nodeType === 11) {
      var kids = newNode.childNodes.slice();
      for (var i = 0; i < kids.length; i++) this.insertBefore(kids[i], refNode);
      newNode.childNodes = [];
      updateSiblings(newNode);
      return newNode;
    }
    var idx = this.childNodes.indexOf(refNode);
    if (idx < 0) return this.appendChild(newNode);
    newNode.parentNode = this;
    this.childNodes.splice(idx, 0, newNode);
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
    for (var i = 0; i < this._attrOrder.length; i++) {
      clone.setAttribute(this._attrOrder[i], this.attributes[this._attrOrder[i]]);
    }
    if (deep) {
      for (var j = 0; j < this.childNodes.length; j++) {
        clone.appendChild(this.childNodes[j].cloneNode(true));
      }
    }
    return clone;
  };

  ElementNode.prototype.setAttribute = function(name, value) {
    name = String(name).toLowerCase();
    if (!(name in this.attributes)) this._attrOrder.push(name);
    this.attributes[name] = String(value);
    if (name === 'class') this.className = String(value);
  };
  ElementNode.prototype.removeAttribute = function(name) {
    name = String(name).toLowerCase();
    if (!(name in this.attributes)) return;
    delete this.attributes[name];
    this._attrOrder.splice(this._attrOrder.indexOf(name), 1);
    if (name === 'class') this.className = '';
  };
  ElementNode.prototype.getAttribute = function(name) {
    name = String(name).toLowerCase();
    return (name in this.attributes) ? this.attributes[name] : null;
  };
  ElementNode.prototype.hasAttribute = function(name) {
    return String(name).toLowerCase() in this.attributes;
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
    for (var i = 0; i < handlers.length; i++) handlers[i](ev);
    return true;
  };
  ElementNode.prototype.focus = function() { doc.activeElement = this; };

  // ---- serialization (innerHTML read), as a browser serializes ----
  function escapeText(s) {
    return String(s).replace(/&/g, '&amp;').replace(/</g, '&lt;')
      .replace(/>/g, '&gt;').replace(/\u00a0/g, '&nbsp;');
  }
  function escapeAttr(s) {
    return String(s).replace(/&/g, '&amp;').replace(/"/g, '&quot;')
      .replace(/\u00a0/g, '&nbsp;');
  }
  function serializeChildren(node) {
    var out = '';
    for (var i = 0; i < node.childNodes.length; i++) {
      var c = node.childNodes[i];
      if (c.nodeType === 3) {
        out += RAW_TEXT[node.localName] ? c.data : escapeText(c.data);
      } else if (c.nodeType === 1) {
        out += '<' + c.localName;
        for (var k = 0; k < c._attrOrder.length; k++) {
          var a = c._attrOrder[k];
          out += ' ' + a + '="' + escapeAttr(c.attributes[a]) + '"';
        }
        out += '>';
        if (!VOID[c.localName]) out += serializeChildren(c) + '</' + c.localName + '>';
      }
    }
    return out;
  }

  // ---- parsing (innerHTML write, and the page a build wrote) ----
  var NAMED_REFS = {amp: '&', lt: '<', gt: '>', quot: '"', apos: "'", nbsp: '\u00a0'};
  function decodeRefs(s) {
    return s.replace(/&(#[xX][0-9a-fA-F]+|#[0-9]+|[a-zA-Z]+);/g, function(m, ref) {
      if (ref.charAt(0) === '#') {
        var hex = ref.charAt(1) === 'x' || ref.charAt(1) === 'X';
        return String.fromCodePoint(parseInt(ref.slice(hex ? 2 : 1), hex ? 16 : 10));
      }
      return (ref in NAMED_REFS) ? NAMED_REFS[ref] : m;
    });
  }
  function isSpace(c) { return c === ' ' || c === '\n' || c === '\t' || c === '\r' || c === '\f'; }

  function parseInto(parent, html) {
    var stack = [parent];
    var n = html.length;
    var i = 0;
    function top() { return stack[stack.length - 1]; }
    function addText(t) { if (t.length > 0) top().appendChild(new TextNode(decodeRefs(t))); }
    while (i < n) {
      var lt = html.indexOf('<', i);
      if (lt < 0) { addText(html.slice(i)); break; }
      addText(html.slice(i, lt));
      if (html.startsWith('<!--', lt)) {
        var endComment = html.indexOf('-->', lt + 4);
        i = endComment < 0 ? n : endComment + 3;
        continue;
      }
      var next = html.charAt(lt + 1);
      if (next === '!' || next === '?') {
        var endDecl = html.indexOf('>', lt);
        i = endDecl < 0 ? n : endDecl + 1;
        continue;
      }
      if (next === '/') {
        var endTag = html.indexOf('>', lt);
        if (endTag < 0) endTag = n;
        var closing = html.slice(lt + 2, endTag).trim().toLowerCase();
        for (var k = stack.length - 1; k > 0; k--) {
          if (stack[k].localName === closing) { stack.length = k; break; }
        }
        i = endTag + 1;
        continue;
      }
      if (!/[A-Za-z]/.test(next)) { addText('<'); i = lt + 1; continue; }
      var j = lt + 1;
      while (j < n && !isSpace(html.charAt(j)) && html.charAt(j) !== '/' && html.charAt(j) !== '>') j++;
      var tag = html.slice(lt + 1, j).toLowerCase();
      var el = doc.createElement(tag);
      var selfClosing = false;
      while (j < n) {
        while (j < n && isSpace(html.charAt(j))) j++;
        var c = html.charAt(j);
        if (c === '>') { j++; break; }
        if (c === '/') { selfClosing = true; j++; continue; }
        var nameStart = j;
        while (j < n && !isSpace(html.charAt(j)) && '/>='.indexOf(html.charAt(j)) < 0) j++;
        if (j === nameStart) { j++; continue; }
        var attrName = html.slice(nameStart, j);
        var attrValue = '';
        var k2 = j;
        while (k2 < n && isSpace(html.charAt(k2))) k2++;
        if (html.charAt(k2) === '=') {
          j = k2 + 1;
          while (j < n && isSpace(html.charAt(j))) j++;
          var q = html.charAt(j);
          if (q === '"' || q === "'") {
            var endQuote = html.indexOf(q, j + 1);
            if (endQuote < 0) endQuote = n;
            attrValue = html.slice(j + 1, endQuote);
            j = endQuote + 1;
          } else {
            var valueStart = j;
            while (j < n && !isSpace(html.charAt(j)) && html.charAt(j) !== '>') j++;
            attrValue = html.slice(valueStart, j);
          }
        }
        if (!el.hasAttribute(attrName)) el.setAttribute(attrName, decodeRefs(attrValue));
      }
      var container = (tag === 'template') ? el.content : el;
      top().appendChild(el);
      if (RAW_TEXT[tag]) {
        var closeAt = html.toLowerCase().indexOf('</' + tag, j);
        if (closeAt < 0) closeAt = n;
        if (closeAt > j) el.appendChild(new TextNode(html.slice(j, closeAt)));
        var closeEnd = html.indexOf('>', closeAt);
        i = closeEnd < 0 ? n : closeEnd + 1;
        continue;
      }
      if (!VOID[tag] && !selfClosing) stack.push(container);
      i = j;
    }
  }

  Object.defineProperty(ElementNode.prototype, 'innerHTML', {
    get: function() { return serializeChildren(this); },
    set: function(val) {
      removeAllChildren(this);
      parseInto(this, String(val == null ? '' : val));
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
  Object.defineProperty(TemplateElement.prototype, 'innerHTML', {
    get: function() { return serializeChildren(this.content); },
    set: function(val) {
      removeAllChildren(this.content);
      parseInto(this.content, String(val == null ? '' : val));
    }
  });

  function findById(node, id) {
    if (node.nodeType === 1 && node.getAttribute('id') === id) return node;
    for (var i = 0; i < node.childNodes.length; i++) {
      var found = findById(node.childNodes[i], id);
      if (found) return found;
    }
    return null;
  }

  var doc = {
    nodeType: 9,
    createElement: function(tag) {
      if (String(tag).toLowerCase() === 'template') return new TemplateElement();
      return new ElementNode(String(tag));
    },
    createTextNode: function(text) { return new TextNode(String(text)); },
    createDocumentFragment: function() { return new DocumentFragment(); },
    getElementById: function(id) { return findById(this.documentElement, String(id)); },
    body: null,
    documentElement: null,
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
  doc.documentElement = new ElementNode('html');
  doc.body = new ElementNode('body');
  doc.documentElement.appendChild(doc.body);

  function childByTag(node, tag) {
    for (var i = 0; node && i < node.childNodes.length; i++) {
      if (node.childNodes[i].localName === tag) return node.childNodes[i];
    }
    return null;
  }

  function parsePage(file) {
    // The page as a document: its <html> element and that element's <body>.
    var holder = new DocumentFragment();
    parseInto(holder, fs.readFileSync(String(file), 'utf8'));
    var html = childByTag(holder, 'html');
    var body = childByTag(html, 'body');
    if (!html || !body) throw new Error('no <html>/<body> in ' + file);
    return {html: html, body: body};
  }
  globalThis.__docsParsePage = function(file) { return parsePage(file).body; };
  globalThis.__docsLoadPage = function(file) {
    var page = parsePage(file);
    doc.documentElement = page.html;
    doc.body = page.body;
    doc.activeElement = null;
    return page.body;
  };

  // ---- fetch: the built site, served from disk at its base path ----
  function SyncThenable(v) { this._v = v; }
  SyncThenable.prototype.then = function(cb) {
    var r = cb(this._v);
    if (r && typeof r.then === 'function') return r;
    return new SyncThenable(r);
  };
  SyncThenable.prototype.catch = function() { return this; };
  var serveDir = '';
  var serveBase = '';
  var fetchedUrls = [];
  globalThis.__docsServeSite = function(dir, base) {
    serveDir = String(dir);
    serveBase = String(base);
  };
  globalThis.__docsFetchedUrls = function() { return fetchedUrls.join(' '); };
  var fetchStub = function(url) {
    url = String(url);
    fetchedUrls.push(url);
    var body = null;
    if (url.charAt(0) === '/' && (serveBase === '' || url.startsWith(serveBase + '/'))) {
      var file = serveDir + url.slice(serveBase.length);
      try {
        if (fs.statSync(file).isFile()) body = fs.readFileSync(file, 'utf8');
      } catch (e) { body = null; }
    }
    return new SyncThenable({
      ok: body !== null,
      status: body !== null ? 200 : 404,
      text: function() { return body !== null ? body : 'Not Found'; }
    });
  };

  // ---- window: location, history and popstate for the SPA client ----
  var windowEventListeners = {};
  var historyStack = ['/'];
  var historyIndex = 0;
  function dispatchPopState() {
    var handlers = (windowEventListeners['popstate'] || []).slice();
    for (var i = 0; i < handlers.length; i++) handlers[i]({type: 'popstate'});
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
  globalThis.__docsStartAt = function(p) {
    historyStack = [String(p)]; historyIndex = 0; win.location.pathname = String(p);
  };

  globalThis.document = doc;
  globalThis.window = win;
  globalThis.fetch = fetchStub;
})();
"""
