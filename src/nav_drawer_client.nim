## Shared `<768px` navigation drawer wiring for the static client
## (`docs_client`) and the SPA mount (`main_web`).
##
## The Tab trap runs only while the drawer is open and the viewport is
## narrow enough that CSS shows the panel as a drawer. On a wide screen
## the Menu button is hidden and the sidebar stays in the page flow, so
## Tab must follow the normal document order.

when not defined(js):
  {.error: "nav_drawer_client.nim requires the JS backend".}

import std/strutils
import isonim/web/dom_api
import isonim/web/web_renderer
import ./components/navigation_view

proc isNodeNil(n: Node): bool {.importcpp: "(# == null)".}
proc elemIsNil(e: Element): bool {.importcpp: "(# == null)".}
proc attrOrEmpty(e: Element; name: cstring): cstring {.importcpp: "(#.getAttribute(#) || '')".}
proc focusElement(e: Element) {.importcpp:
  "(function(el){if(el && el.focus) el.focus();})(#)".}
proc eventKey(e: Event): cstring {.importcpp: "(#.key || '')".}
proc eventShiftKey(e: Event): bool {.importcpp: "(!!#.shiftKey)".}
proc eventPreventDefault(e: Event) {.importcpp:
  "(function(ev){if(ev && ev.preventDefault) ev.preventDefault();})(#)".}
proc documentActiveElement(): Element {.importcpp:
  "((typeof document !== 'undefined' && document.activeElement) ? document.activeElement : null)".}
proc sameNode(a, b: Node): bool {.importcpp: "(# === #)".}
proc drawerMediaMatch(): int {.importcpp:
  """(function(){
    try {
      if (typeof window === 'undefined' || !window.matchMedia) return -1;
      return window.matchMedia('(max-width: 768px)').matches ? 1 : 0;
    } catch (e) { return -1; }
  })()""".}

proc hasClassToken(e: Element; cls: cstring): bool {.importcpp: """
(function(el, c){
  var raw = (el.getAttribute && el.getAttribute('class')) || el.className || '';
  var parts = String(raw).split(/\s+/);
  for (var i = 0; i < parts.length; i++) {
    if (parts[i] === c) return true;
  }
  return false;
})(#, #)""".}

proc findAllElementsByClass(root: Node; cls: cstring): seq[Element] =
  if root.isNodeNil: return
  if root.nodeType == 1:
    let el = Element(root)
    if hasClassToken(el, cls):
      result.add el
  for child in root.childNodes:
    result.add findAllElementsByClass(child, cls)

proc isFocusableTag(el: Element): bool =
  let tag = ($el.tagName).toLowerAscii
  tag == "a" or tag == "button"

proc findFocusableElements(root: Node): seq[Element] =
  if root.isNodeNil: return
  if root.nodeType == 1:
    let el = Element(root)
    if isFocusableTag(el): result.add el
  for child in root.childNodes:
    result.add findFocusableElements(child)

proc findAnchors(root: Node): seq[Element] =
  if root.isNodeNil: return
  if root.nodeType == 1:
    let el = Element(root)
    if ($el.tagName).toLowerAscii == "a": result.add el
  for child in root.childNodes:
    result.add findAnchors(child)

proc drawerShownAsDrawer(): bool =
  ## True when the CSS breakpoint presents the panel as an overlay drawer.
  ## A host with no `matchMedia` (the Node mount shims) is treated as that
  ## narrow layout so the existing drawer-mount suite still covers the trap.
  let matched = drawerMediaMatch()
  if matched < 0: true else: matched == 1

proc wireNavDrawer*[R](r: R; root: Node) =
  ## Wires the hamburger button to open and close the drawer body. Opening
  ## moves focus to the first focusable element in the panel. Tab and
  ## Shift+Tab wrap between the Menu button and the panel only while the
  ## drawer is open and shown as a drawer. Escape closes and returns focus
  ## to the button. A click on a link inside the panel closes it.
  let toggles = findAllElementsByClass(root, cstring(navDrawerToggleClass))
  let bodies = findAllElementsByClass(root, cstring(navDrawerBodyClass))
  if toggles.len == 0 or bodies.len == 0: return
  let toggleEl = toggles[0]
  let bodyEl = bodies[0]

  proc isOpen(): bool =
    ($attrOrEmpty(bodyEl, "data-open")) == "true"

  proc trapFocusables(): seq[Element] =
    result.add toggleEl
    result.add findFocusableElements(Node(bodyEl))

  proc setOpen(open: bool) =
    setAttribute(bodyEl, "data-open", cstring(if open: "true" else: "false"))
    setAttribute(toggleEl, "aria-expanded", cstring(if open: "true" else: "false"))
    if open:
      let focusables = findFocusableElements(Node(bodyEl))
      if focusables.len > 0: focusElement(focusables[0])
    else:
      focusElement(toggleEl)

  proc onToggleClick(ev: Event) {.closure.} = setOpen(not isOpen())

  proc onDrawerKeydown(ev: Event) {.closure.} =
    case $eventKey(ev)
    of "Escape":
      if isOpen(): setOpen(false)
    of "Tab":
      if not isOpen() or not drawerShownAsDrawer(): return
      let focusables = trapFocusables()
      if focusables.len == 0: return
      let first = focusables[0]
      let last = focusables[^1]
      let active = documentActiveElement()
      if not elemIsNil(active):
        if eventShiftKey(ev) and sameNode(Node(active), Node(first)):
          eventPreventDefault(ev)
          focusElement(last)
        elif (not eventShiftKey(ev)) and sameNode(Node(active), Node(last)):
          eventPreventDefault(ev)
          focusElement(first)
    else: discard

  proc onDrawerLinkClick(ev: Event) {.closure.} =
    if isOpen(): setOpen(false)

  r.addEventListener(toggleEl, "click", onToggleClick)
  r.addEventListener(toggleEl, "keydown", onDrawerKeydown)
  r.addEventListener(bodyEl, "keydown", onDrawerKeydown)
  for a in findAnchors(Node(bodyEl)):
    r.addEventListener(a, "click", onDrawerLinkClick)
