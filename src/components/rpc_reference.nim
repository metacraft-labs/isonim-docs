## isonim-docs Layer 2 — JSON-RPC 2.0 / MCP / DAP / OpenRPC Reference
## Component (`rpc_reference.nim`).
##
## Byte-for-byte identical `renderRpcReference*[R, E]` (MockRenderer / browser DOM)
## and `renderRpcReferenceHtml*` (SSR string mode) inside `.docs-ref-layout`,
## delegating schema rendering to shared `components/schema_tree.nim`.

import std/strutils
import isonim/ssr/escape
import ../core/rpc_ingest
import ../core/rpc_reference_vm
import ./schema_tree

const
  rpcLayoutClass* = "docs-ref-layout docs-rpc-layout"
  rpcNavClass* = "docs-ref-nav docs-rpc-nav"
  rpcContentClass* = "docs-ref-main docs-rpc-content"
  rpcRailClass* = "docs-ref-rail docs-rpc-examples"
  rpcErrorClass* = "docs-rpc-errors"
  rpcErrorTableClass* = "docs-ref-table docs-rpc-error-table"

proc kindBadgeInfo(k: RpcEntryKind): tuple[cls, label: string] =
  case k
  of rekTool: ("docs-badge-mcp-tool", "MCP TOOL")
  of rekResource: ("docs-badge-dir-s2c", "MCP RESOURCE")
  of rekPrompt: ("docs-badge-notification", "MCP PROMPT")
  of rekMethod: ("docs-badge-post", "METHOD")
  of rekNotification: ("docs-badge-notification", "NOTIFICATION")
  of rekEvent: ("docs-badge-notification", "EVENT")

proc dirBadgeInfo(d: RpcDirection): tuple[cls, label, short: string] =
  case d
  of rdClientToServer: ("docs-badge-dir-c2s", "CLIENT→SERVER", "C→S")
  of rdServerToClient: ("docs-badge-dir-s2c", "SERVER→CLIENT", "S→C")
  of rdBidirectional: ("docs-badge-patch", "BIDIRECTIONAL", "C↔S")

proc protocolLabel(p: RpcProtocolKind): string =
  case p
  of rpkJsonRpc2: "JSON-RPC 2.0"
  of rpkMcp: "MCP"
  of rpkDap: "DAP"
  of rpkOpenRpc: "OpenRPC 1.3"

# --- Tree mode (MockRenderer / browser DOM) -------------------------------

proc makeBadge[R, E](r: R; cls, label: string): E =
  let span = r.createElement("span")
  r.setAttribute(span, "class", "docs-badge " & cls)
  r.appendChild(span, r.createTextNode(label))
  span

proc addTd[R, E](r: R; tr: E; tag, txt: string; cls = "") =
  let td = r.createElement(tag)
  if cls.len > 0: r.setAttribute(td, "class", cls)
  r.appendChild(td, r.createTextNode(txt))
  r.appendChild(tr, td)

proc renderRpcNav[R, E](r: R; vm: RpcMcpReferenceVM; groups: seq[RpcNamespaceGroup];
                        sidebarExtras: proc(nav: E) = nil): E =
  let nav = r.createElement("nav")
  r.setAttribute(nav, "class", rpcNavClass)
  r.setAttribute(nav, "aria-label", "Protocol namespaces")

  let hdr = r.createElement("div")
  r.setAttribute(hdr, "class", "docs-ref-nav-header")
  let titleEl = r.createElement("span")
  r.setAttribute(titleEl, "class", "docs-ref-nav-title")
  r.appendChild(titleEl, r.createTextNode(protocolLabel(vm.spec.protocol)))
  r.appendChild(hdr, titleEl)
  if vm.spec.version.len > 0:
    r.appendChild(hdr, makeBadge[R, E](r, "docs-badge-optional docs-tabular", "v" & vm.spec.version))
  r.appendChild(nav, hdr)

  let search = r.createElement("input")
  r.setAttribute(search, "type", "search")
  r.setAttribute(search, "class", "docs-ref-search docs-rpc-search")
  r.setAttribute(search, "placeholder", "Filter tools, methods, errors… (/)")
  r.setAttribute(search, "aria-label", "Filter protocol entries")
  r.setAttribute(search, "value", vm.searchQuery.val)
  r.appendChild(nav, search)

  let tree = r.createElement("div")
  r.setAttribute(tree, "class", "docs-rpc-ns-tree")
  r.setAttribute(tree, "role", "tree")
  for grp in groups:
    let sec = r.createElement("div")
    r.setAttribute(sec, "class", "docs-rpc-ns-group")
    let nsBtn = r.createElement("button")
    r.setAttribute(nsBtn, "type", "button")
    r.setAttribute(nsBtn, "class", "docs-rpc-ns-heading")
    r.setAttribute(nsBtn, "data-rpc-ns", grp.name)
    r.setAttribute(nsBtn, "aria-pressed", (if grp.isActive: "true" else: "false"))
    r.appendChild(nsBtn, r.createTextNode(grp.name & " (" & $grp.count & ")"))
    r.appendChild(sec, nsBtn)

    let ul = r.createElement("ul")
    r.setAttribute(ul, "class", "docs-rpc-ns-list")
    for item in grp.entries:
      let li = r.createElement("li")
      r.setAttribute(li, "role", "treeitem")
      let a = r.createElement("a")
      r.setAttribute(a, "class", "docs-rpc-nav-link")
      r.setAttribute(a, "href", "#" & item.anchorId)
      r.setAttribute(a, "data-rpc-target", item.anchorId)
      if item.anchorId == vm.activeEntryAnchor.val:
        r.setAttribute(a, "aria-current", "location")
      let (dCls, _, dShort) = dirBadgeInfo(item.direction)
      r.appendChild(a, makeBadge[R, E](r, dCls & " docs-badge-compact", dShort))
      let nm = r.createElement("span")
      r.setAttribute(nm, "class", "docs-rpc-nav-name docs-no-ligatures")
      r.appendChild(nm, r.createTextNode(item.name))
      r.appendChild(a, nm)
      r.appendChild(li, a)
      r.appendChild(ul, li)
    r.appendChild(sec, ul)
    r.appendChild(tree, sec)
  r.appendChild(nav, tree)
  if sidebarExtras != nil:
    sidebarExtras(nav)
  nav

proc renderErrorTable[R, E](r: R; rows: seq[RpcErrorRow]): E =
  let wrap = r.createElement("div")
  r.setAttribute(wrap, "class", "docs-ref-table-wrap")
  let tbl = r.createElement("table")
  r.setAttribute(tbl, "class", rpcErrorTableClass)
  let thead = r.createElement("thead")
  let htr = r.createElement("tr")
  for h in ["Code", "Name", "Retryable", "Description"]:
    addTd[R, E](r, htr, "th", h)
  r.appendChild(thead, htr)
  r.appendChild(tbl, thead)
  let tbody = r.createElement("tbody")
  for row in rows:
    let tr = r.createElement("tr")
    let cTd = r.createElement("td")
    let badgeCls = if row.isStandard: "docs-badge-exit-2 docs-tabular" else: "docs-badge-exit-1 docs-tabular"
    r.appendChild(cTd, makeBadge[R, E](r, badgeCls, $row.code))
    r.appendChild(tr, cTd)
    addTd[R, E](r, tr, "td", row.name, "docs-mono")
    let rTd = r.createElement("td")
    r.appendChild(rTd, makeBadge[R, E](r,
      if row.retryable: "docs-badge-exit-0" else: "docs-badge-optional",
      if row.retryable: "RETRYABLE" else: "NO"))
    r.appendChild(tr, rTd)
    let dTd = r.createElement("td")
    r.appendChild(dTd, r.createTextNode(if row.summary.len > 0: row.summary else: row.description))
    if row.hasDataSchema:
      r.appendChild(dTd, renderSchemaTree[R, E](r, row.dataTree))
    r.appendChild(tr, dTd)
    r.appendChild(tbody, tr)
  r.appendChild(tbl, tbody)
  r.appendChild(wrap, tbl)
  wrap

proc renderRpcEntry[R, E](r: R; evm: RpcEntryViewModel): E =
  let e = evm.spec
  let sec = r.createElement("section")
  r.setAttribute(sec, "class", "docs-rpc-entry")
  r.setAttribute(sec, "id", evm.anchorId)
  r.setAttribute(sec, "data-rpc-anchor", evm.anchorId)

  let hdr = r.createElement("div")
  r.setAttribute(hdr, "class", "docs-rpc-entry-header")
  let (kCls, kLbl) = kindBadgeInfo(e.kind)
  r.appendChild(hdr, makeBadge[R, E](r, kCls, kLbl))
  let (dCls, dLbl, _) = dirBadgeInfo(e.direction)
  r.appendChild(hdr, makeBadge[R, E](r, dCls, dLbl))
  if e.deprecated:
    r.appendChild(hdr, makeBadge[R, E](r, "docs-badge-deprecated", "DEPRECATED"))
  r.appendChild(sec, hdr)

  let h2 = r.createElement("h2")
  r.setAttribute(h2, "class", "docs-rpc-entry-title docs-no-ligatures")
  let headingTxt = if e.kind == rekResource and e.uriTemplate.len > 0: e.uriTemplate else: e.name
  r.appendChild(h2, r.createTextNode(headingTxt))
  r.appendChild(sec, h2)

  # Capability & MCP safety annotation chips
  if e.requiredCapabilities.len > 0 or e.annotations.present or e.mimeType.len > 0:
    let chips = r.createElement("div")
    r.setAttribute(chips, "class", "docs-rpc-chips")
    if e.mimeType.len > 0:
      r.appendChild(chips, makeBadge[R, E](r, "docs-badge-optional", "MIME: " & e.mimeType))
    for cap in e.requiredCapabilities:
      r.appendChild(chips, makeBadge[R, E](r, "docs-badge-dir-c2s", "CAPABILITY: " & cap))
    if e.annotations.present:
      if e.annotations.readOnlyHint:
        r.appendChild(chips, makeBadge[R, E](r, "docs-badge-get", "READ-ONLY"))
      if e.annotations.destructiveHint:
        r.appendChild(chips, makeBadge[R, E](r, "docs-badge-required", "DESTRUCTIVE"))
      if e.annotations.idempotentHint:
        r.appendChild(chips, makeBadge[R, E](r, "docs-badge-post", "IDEMPOTENT"))
      if e.annotations.requiresHumanApproval:
        r.appendChild(chips, makeBadge[R, E](r, "docs-badge-experimental", "HITL APPROVAL"))
    r.appendChild(sec, chips)

  if e.summary.len > 0:
    let p = r.createElement("p")
    r.setAttribute(p, "class", "docs-rpc-summary")
    r.appendChild(p, r.createTextNode(e.summary))
    r.appendChild(sec, p)
  if e.description.len > 0 and e.description != e.summary:
    let p = r.createElement("p")
    r.setAttribute(p, "class", "docs-rpc-desc")
    appendInlineCode[R, E](r, p, e.description)
    r.appendChild(sec, p)

  if evm.hasInputSchema:
    let h3 = r.createElement("h3")
    r.setAttribute(h3, "class", "docs-ref-subheading")
    r.appendChild(h3, r.createTextNode(if e.kind == rekTool: "Input Schema" else: "Parameters"))
    r.appendChild(sec, h3)
    r.appendChild(sec, renderSchemaTree[R, E](r, evm.inputTree))

  if e.kind in {rekNotification, rekEvent}:
    let note = r.createElement("div")
    r.setAttribute(note, "class", "docs-rpc-notif-callout")
    r.appendChild(note, r.createTextNode("No response (fire-and-forget notification / event)"))
    r.appendChild(sec, note)
  elif evm.hasOutputSchema:
    let h3 = r.createElement("h3")
    r.setAttribute(h3, "class", "docs-ref-subheading")
    r.appendChild(h3, r.createTextNode(if e.kind == rekTool: "Output Schema" else: "Returns"))
    r.appendChild(sec, h3)
    r.appendChild(sec, renderSchemaTree[R, E](r, evm.outputTree))

  if evm.entryErrors.len > 0:
    let h3 = r.createElement("h3")
    r.setAttribute(h3, "class", "docs-ref-subheading")
    r.appendChild(h3, r.createTextNode("Method Errors"))
    r.appendChild(sec, h3)
    r.appendChild(sec, renderErrorTable[R, E](r, evm.entryErrors))

  sec

proc renderRpcRail[R, E](r: R; vm: RpcMcpReferenceVM; entries: seq[RpcEntryViewModel]): E =
  let rail = r.createElement("aside")
  r.setAttribute(rail, "class", rpcRailClass)
  r.setAttribute(rail, "aria-label", "Protocol Wire and SDK Examples")
  let curDialect = vm.selectedExampleDialect.val
  let curPane = vm.selectedWirePane.val
  let curTransport = vm.selectedTransport.val

  for evm in entries:
    let card = r.createElement("div")
    r.setAttribute(card, "class", "docs-ref-code-card docs-rpc-example-card")
    r.setAttribute(card, "data-rpc-anchor", evm.anchorId)

    let top = r.createElement("div")
    r.setAttribute(top, "class", "docs-ref-code-card-head")
    let title = r.createElement("span")
    r.setAttribute(title, "class", "docs-ref-code-card-label docs-no-ligatures")
    r.appendChild(title, r.createTextNode(evm.spec.name))
    r.appendChild(top, title)
    let headActs = r.createElement("div")
    r.setAttribute(headActs, "class", "docs-rpc-card-head-actions")
    r.appendChild(headActs, makeBadge[R, E](r, "docs-badge-optional", transportLabel(curTransport)))
    let copyBtn = r.createElement("button")
    r.setAttribute(copyBtn, "type", "button")
    r.setAttribute(copyBtn, "class", "docs-ref-btn-copy")
    r.setAttribute(copyBtn, "data-rpc-copy", evm.anchorId)
    r.appendChild(copyBtn, r.createTextNode("Copy"))
    r.appendChild(headActs, copyBtn)
    r.appendChild(top, headActs)
    r.appendChild(card, top)

    # Dialect switcher tabs
    let dTabs = r.createElement("div")
    r.setAttribute(dTabs, "class", "docs-ref-segmented docs-rpc-dialect-tabs")
    r.setAttribute(dTabs, "role", "tablist")
    for ex in evm.sdkExamples:
      let btn = r.createElement("button")
      r.setAttribute(btn, "type", "button")
      r.setAttribute(btn, "class", "docs-ref-seg-btn")
      r.setAttribute(btn, "role", "tab")
      r.setAttribute(btn, "aria-selected", (if ex.dialect == curDialect: "true" else: "false"))
      r.setAttribute(btn, "data-rpc-dialect", dialectToString(ex.dialect))
      r.appendChild(btn, r.createTextNode(ex.label))
      r.appendChild(dTabs, btn)
    r.appendChild(card, dTabs)

    # Wire Request / Response / Error sub-tabs when Wire JSON-RPC is active
    if curDialect == redWireJsonRpc:
      let wTabs = r.createElement("div")
      r.setAttribute(wTabs, "class", "docs-ref-segmented docs-rpc-wire-tabs")
      r.setAttribute(wTabs, "role", "tablist")
      for (p, key, lbl) in [(rwpRequest, "request", "Request"), (rwpResponse, "response", "Response"), (rwpError, "error", "Error")]:
        let b = r.createElement("button")
        r.setAttribute(b, "type", "button")
        r.setAttribute(b, "class", "docs-ref-seg-btn")
        r.setAttribute(b, "role", "tab")
        r.setAttribute(b, "aria-selected", (if curPane == p: "true" else: "false"))
        r.setAttribute(b, "data-rpc-wire-pane", key)
        r.appendChild(b, r.createTextNode(lbl))
        r.appendChild(wTabs, b)
      r.appendChild(card, wTabs)

    var activeCode = evm.wireRequest
    var activeLang = "json"
    if curDialect == redWireJsonRpc:
      activeCode = case curPane
        of rwpRequest: evm.wireRequest
        of rwpResponse: evm.wireResponse
        of rwpError: evm.wireError
    else:
      for ex in evm.sdkExamples:
        if ex.dialect == curDialect:
          activeCode = ex.code
          activeLang = ex.lang
          break

    let pre = r.createElement("pre")
    r.setAttribute(pre, "class", "docs-ref-code-pre")
    let code = r.createElement("code")
    r.setAttribute(code, "class", "language-" & activeLang)
    r.appendChild(code, r.createTextNode(activeCode))
    r.appendChild(pre, code)
    r.appendChild(card, pre)
    r.appendChild(rail, card)

  rail

proc renderRpcReference*[R, E](r: R; vm: RpcMcpReferenceVM;
                               sidebarExtras: proc(nav: E) = nil): E =
  let groups = vm.namespaceTree.val
  let entries = vm.visibleEntries.val
  let errRows = vm.errorCatalog.val

  let layout = r.createElement("div")
  r.setAttribute(layout, "class", rpcLayoutClass)
  r.setAttribute(layout, "data-ref-kind", "rpc")

  if vm.errors.len > 0:
    let err = r.createElement("div")
    r.setAttribute(err, "class", rpcErrorClass)
    r.appendChild(err, r.createTextNode("This protocol specification could not be fully parsed: " &
      vm.errors.join("; ")))
    r.appendChild(layout, err)

  r.appendChild(layout, renderRpcNav[R, E](r, vm, groups, sidebarExtras))

  let mainCol = r.createElement("div")
  r.setAttribute(mainCol, "class", rpcContentClass)

  # Protocol overview & transport/auth strip
  if vm.spec.description.len > 0 or vm.spec.transports.len > 0 or vm.spec.authSummary.len > 0:
    let metaCard = r.createElement("div")
    r.setAttribute(metaCard, "class", "docs-rpc-overview")
    if vm.spec.description.len > 0:
      let p = r.createElement("p")
      r.setAttribute(p, "class", "docs-rpc-overview-desc")
      appendInlineCode[R, E](r, p, vm.spec.description)
      r.appendChild(metaCard, p)
    if vm.spec.transports.len > 0:
      let bar = r.createElement("div")
      r.setAttribute(bar, "class", "docs-rpc-chips")
      for t in vm.spec.transports:
        r.appendChild(bar, makeBadge[R, E](r, "docs-badge-dir-s2c", "TRANSPORT: " & transportLabel(t)))
      r.appendChild(metaCard, bar)
    if vm.spec.authSummary.len > 0:
      let note = r.createElement("div")
      r.setAttribute(note, "class", "docs-rpc-auth-note")
      r.appendChild(note, makeBadge[R, E](r, "docs-badge-dir-c2s", "AUTH"))
      let txt = r.createElement("span")
      r.setAttribute(txt, "class", "docs-rpc-auth-text")
      appendInlineCode[R, E](r, txt, vm.spec.authSummary)
      r.appendChild(note, txt)
      r.appendChild(metaCard, note)
    r.appendChild(mainCol, metaCard)

  for evm in entries:
    r.appendChild(mainCol, renderRpcEntry[R, E](r, evm))

  if errRows.len > 0:
    let errSec = r.createElement("section")
    r.setAttribute(errSec, "class", "docs-rpc-error-catalog")
    r.setAttribute(errSec, "id", "rpc-error-catalog")
    let h2 = r.createElement("h2")
    r.setAttribute(h2, "class", "docs-ref-section-title")
    r.appendChild(h2, r.createTextNode("Error Code Catalog"))
    r.appendChild(errSec, h2)
    r.appendChild(errSec, renderErrorTable[R, E](r, errRows))
    r.appendChild(mainCol, errSec)

  r.appendChild(layout, mainCol)
  r.appendChild(layout, renderRpcRail[R, E](r, vm, entries))
  layout

# --- SSR string mode (byte-for-byte identical) ----------------------------

proc badgeHtml(cls, label: string): string =
  "<span class=\"docs-badge " & cls & "\">" & escapeHtml(label) & "</span>"

proc rpcNavHtml(vm: RpcMcpReferenceVM; groups: seq[RpcNamespaceGroup];
                sidebarExtrasHtml = ""): string =
  result = "<nav class=\"" & rpcNavClass & "\" aria-label=\"Protocol namespaces\">" &
    "<div class=\"docs-ref-nav-header\"><span class=\"docs-ref-nav-title\">" &
    escapeHtml(protocolLabel(vm.spec.protocol)) & "</span>"
  if vm.spec.version.len > 0:
    result.add badgeHtml("docs-badge-optional docs-tabular", "v" & vm.spec.version)
  result.add "</div>" &
    "<input type=\"search\" class=\"docs-ref-search docs-rpc-search\" placeholder=\"Filter tools, methods, errors… (/)\" aria-label=\"Filter protocol entries\" value=\"" &
    escapeAttr(vm.searchQuery.val) & "\" />" &
    "<div class=\"docs-rpc-ns-tree\" role=\"tree\">"
  for grp in groups:
    result.add "<div class=\"docs-rpc-ns-group\"><button type=\"button\" class=\"docs-rpc-ns-heading\" data-rpc-ns=\"" &
      escapeAttr(grp.name) & "\" aria-pressed=\"" & (if grp.isActive: "true" else: "false") & "\">" &
      escapeHtml(grp.name & " (" & $grp.count & ")") & "</button><ul class=\"docs-rpc-ns-list\">"
    for item in grp.entries:
      let curAttr = if item.anchorId == vm.activeEntryAnchor.val: " aria-current=\"location\"" else: ""
      let (dCls, _, dShort) = dirBadgeInfo(item.direction)
      result.add "<li role=\"treeitem\"><a class=\"docs-rpc-nav-link\" href=\"#" &
        escapeAttr(item.anchorId) & "\" data-rpc-target=\"" & escapeAttr(item.anchorId) & "\"" &
        curAttr & ">" & badgeHtml(dCls & " docs-badge-compact", dShort) &
        "<span class=\"docs-rpc-nav-name docs-no-ligatures\">" & escapeHtml(item.name) & "</span></a></li>"
    result.add "</ul></div>"
  result.add "</div>" & sidebarExtrasHtml & "</nav>"

proc errorTableHtml(rows: seq[RpcErrorRow]): string =
  result = "<div class=\"docs-ref-table-wrap\"><table class=\"" & rpcErrorTableClass &
    "\"><thead><tr><th>Code</th><th>Name</th><th>Retryable</th><th>Description</th></tr></thead><tbody>"
  for row in rows:
    let badgeCls = if row.isStandard: "docs-badge-exit-2 docs-tabular" else: "docs-badge-exit-1 docs-tabular"
    result.add "<tr><td>" & badgeHtml(badgeCls, $row.code) &
      "</td><td class=\"docs-mono\">" & escapeHtml(row.name) & "</td><td>" &
      badgeHtml(if row.retryable: "docs-badge-exit-0" else: "docs-badge-optional",
        if row.retryable: "RETRYABLE" else: "NO") & "</td><td>" &
      escapeHtml(if row.summary.len > 0: row.summary else: row.description)
    if row.hasDataSchema:
      result.add renderSchemaTreeHtml(row.dataTree)
    result.add "</td></tr>"
  result.add "</tbody></table></div>"

proc rpcEntryHtml(evm: RpcEntryViewModel): string =
  let e = evm.spec
  let (kCls, kLbl) = kindBadgeInfo(e.kind)
  let (dCls, dLbl, _) = dirBadgeInfo(e.direction)
  let headingTxt = if e.kind == rekResource and e.uriTemplate.len > 0: e.uriTemplate else: e.name
  result = "<section class=\"docs-rpc-entry\" id=\"" & escapeAttr(evm.anchorId) &
    "\" data-rpc-anchor=\"" & escapeAttr(evm.anchorId) & "\">"
  result.add "<div class=\"docs-rpc-entry-header\">" & badgeHtml(kCls, kLbl) & badgeHtml(dCls, dLbl)
  if e.deprecated: result.add badgeHtml("docs-badge-deprecated", "DEPRECATED")
  result.add "</div><h2 class=\"docs-rpc-entry-title docs-no-ligatures\">" &
    escapeHtml(headingTxt) & "</h2>"

  if e.requiredCapabilities.len > 0 or e.annotations.present or e.mimeType.len > 0:
    result.add "<div class=\"docs-rpc-chips\">"
    if e.mimeType.len > 0: result.add badgeHtml("docs-badge-optional", "MIME: " & e.mimeType)
    for cap in e.requiredCapabilities: result.add badgeHtml("docs-badge-dir-c2s", "CAPABILITY: " & cap)
    if e.annotations.present:
      if e.annotations.readOnlyHint: result.add badgeHtml("docs-badge-get", "READ-ONLY")
      if e.annotations.destructiveHint: result.add badgeHtml("docs-badge-required", "DESTRUCTIVE")
      if e.annotations.idempotentHint: result.add badgeHtml("docs-badge-post", "IDEMPOTENT")
      if e.annotations.requiresHumanApproval: result.add badgeHtml("docs-badge-experimental", "HITL APPROVAL")
    result.add "</div>"

  if e.summary.len > 0:
    result.add "<p class=\"docs-rpc-summary\">" & escapeHtml(e.summary) & "</p>"
  if e.description.len > 0 and e.description != e.summary:
    result.add "<p class=\"docs-rpc-desc\">" & inlineCodeHtml(e.description) & "</p>"

  if evm.hasInputSchema:
    result.add "<h3 class=\"docs-ref-subheading\">" &
      (if e.kind == rekTool: "Input Schema" else: "Parameters") & "</h3>" &
      renderSchemaTreeHtml(evm.inputTree)

  if e.kind in {rekNotification, rekEvent}:
    result.add "<div class=\"docs-rpc-notif-callout\">No response (fire-and-forget notification / event)</div>"
  elif evm.hasOutputSchema:
    result.add "<h3 class=\"docs-ref-subheading\">" &
      (if e.kind == rekTool: "Output Schema" else: "Returns") & "</h3>" &
      renderSchemaTreeHtml(evm.outputTree)

  if evm.entryErrors.len > 0:
    result.add "<h3 class=\"docs-ref-subheading\">Method Errors</h3>" & errorTableHtml(evm.entryErrors)
  result.add "</section>"

proc rpcRailHtml(vm: RpcMcpReferenceVM; entries: seq[RpcEntryViewModel]): string =
  result = "<aside class=\"" & rpcRailClass & "\" aria-label=\"Protocol Wire and SDK Examples\">"
  let curDialect = vm.selectedExampleDialect.val
  let curPane = vm.selectedWirePane.val
  let curTransport = vm.selectedTransport.val
  for evm in entries:
    result.add "<div class=\"docs-ref-code-card docs-rpc-example-card\" data-rpc-anchor=\"" &
      escapeAttr(evm.anchorId) & "\"><div class=\"docs-ref-code-card-head\">" &
      "<span class=\"docs-ref-code-card-label docs-no-ligatures\">" & escapeHtml(evm.spec.name) & "</span>" &
      "<div class=\"docs-rpc-card-head-actions\">" &
      badgeHtml("docs-badge-optional", transportLabel(curTransport)) &
      "<button type=\"button\" class=\"docs-ref-btn-copy\" data-rpc-copy=\"" &
      escapeAttr(evm.anchorId) & "\">Copy</button></div></div>"
    result.add "<div class=\"docs-ref-segmented docs-rpc-dialect-tabs\" role=\"tablist\">"
    for ex in evm.sdkExamples:
      result.add "<button type=\"button\" class=\"docs-ref-seg-btn\" role=\"tab\" aria-selected=\"" &
        (if ex.dialect == curDialect: "true" else: "false") & "\" data-rpc-dialect=\"" &
        dialectToString(ex.dialect) & "\">" & escapeHtml(ex.label) & "</button>"
    result.add "</div>"
    if curDialect == redWireJsonRpc:
      result.add "<div class=\"docs-ref-segmented docs-rpc-wire-tabs\" role=\"tablist\">"
      for (p, key, lbl) in [(rwpRequest, "request", "Request"), (rwpResponse, "response", "Response"), (rwpError, "error", "Error")]:
        result.add "<button type=\"button\" class=\"docs-ref-seg-btn\" role=\"tab\" aria-selected=\"" &
          (if curPane == p: "true" else: "false") & "\" data-rpc-wire-pane=\"" & key & "\">" & lbl & "</button>"
      result.add "</div>"
    var activeCode = evm.wireRequest
    var activeLang = "json"
    if curDialect == redWireJsonRpc:
      activeCode = case curPane
        of rwpRequest: evm.wireRequest
        of rwpResponse: evm.wireResponse
        of rwpError: evm.wireError
    else:
      for ex in evm.sdkExamples:
        if ex.dialect == curDialect:
          activeCode = ex.code
          activeLang = ex.lang
          break
    result.add "<pre class=\"docs-ref-code-pre\"><code class=\"language-" & escapeAttr(activeLang) &
      "\">" & escapeHtml(activeCode) & "</code></pre></div>"
  result.add "</aside>"

proc renderRpcReferenceHtml*(vm: RpcMcpReferenceVM; sidebarExtrasHtml = ""): string =
  let groups = vm.namespaceTree.val
  let entries = vm.visibleEntries.val
  let errRows = vm.errorCatalog.val
  result = "<div class=\"" & rpcLayoutClass & "\" data-ref-kind=\"rpc\">"
  if vm.errors.len > 0:
    result.add "<div class=\"" & rpcErrorClass & "\">This protocol specification could not be fully parsed: " &
      escapeHtml(vm.errors.join("; ")) & "</div>"
  result.add rpcNavHtml(vm, groups, sidebarExtrasHtml)
  result.add "<div class=\"" & rpcContentClass & "\">"
  if vm.spec.description.len > 0 or vm.spec.transports.len > 0 or vm.spec.authSummary.len > 0:
    result.add "<div class=\"docs-rpc-overview\">"
    if vm.spec.description.len > 0:
      result.add "<p class=\"docs-rpc-overview-desc\">" & inlineCodeHtml(vm.spec.description) & "</p>"
    if vm.spec.transports.len > 0:
      result.add "<div class=\"docs-rpc-chips\">"
      for t in vm.spec.transports:
        result.add badgeHtml("docs-badge-dir-s2c", "TRANSPORT: " & transportLabel(t))
      result.add "</div>"
    if vm.spec.authSummary.len > 0:
      result.add "<div class=\"docs-rpc-auth-note\">" &
        badgeHtml("docs-badge-dir-c2s", "AUTH") &
        "<span class=\"docs-rpc-auth-text\">" & inlineCodeHtml(vm.spec.authSummary) & "</span></div>"
    result.add "</div>"
  for evm in entries:
    result.add rpcEntryHtml(evm)
  if errRows.len > 0:
    result.add "<section class=\"docs-rpc-error-catalog\" id=\"rpc-error-catalog\">" &
      "<h2 class=\"docs-ref-section-title\">Error Code Catalog</h2>" &
      errorTableHtml(errRows) & "</section>"
  result.add "</div>"
  result.add rpcRailHtml(vm, entries)
  result.add "</div>"
