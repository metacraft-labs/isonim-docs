## isonim-docs Layer 2 — rendering for the symbol reference ViewModels
## (`SymbolReferenceViewModel` for M8 backward compatibility + reactive
## `SymbolReferenceVM` for SOTA multi-language Library API reference).
##
## Byte-for-byte identical `renderSymbolReference*[R, E]` and
## `renderSymbolReferenceHtml*` across both types.

import std/[strutils, sets]
import isonim/ssr/escape
import ../core/symbol_reference_vm
import ../core/url_safety

const
  symLayoutClass* = "docs-sym-layout"
  symRichLayoutClass* = "docs-ref-layout docs-ref-layout--two-col docs-sym-layout"
  symNavClass* = "docs-sym-nav"
  symNavListClass* = "docs-sym-nav-list"
  symNavLinkClass* = "docs-sym-nav-link"
  symNavKindClass* = "docs-sym-nav-kind"
  symContentClass* = "docs-sym-content"
  symModuleDocClass* = "docs-sym-module-doc"
  symEntryClass* = "docs-sym-entry"
  symEntryTitleClass* = "docs-sym-entry-title"
  symKindClass* = "docs-sym-kind"
  symNameClass* = "docs-sym-name"
  symSignatureClass* = "docs-sym-signature"
  symDocClass* = "docs-sym-doc"
  symPragmasClass* = "docs-sym-pragmas"
  symErrorClass* = "docs-sym-errors"
  symAnchorAttr* = "data-sym-anchor"
  symTargetAttr* = "data-sym-target"

proc sigTokenCssClass(k: SignatureTokenKind): string =
  case k
  of stkKeyword: "tok-keyword"
  of stkIdent: "tok-function"
  of stkTypeRef: "tok-type"
  of stkGenericParam: "tok-parameter"
  of stkPunctuation, stkOperator: "tok-operator"
  of stkLiteral: "tok-string"
  of stkLifetime: "tok-parameter"
  of stkAttribute: "tok-comment"
  of stkWhitespace: ""

# ==========================================================================
# M8 Legacy Snapshot Renderer (100% preserved for existing tests/callers)
# ==========================================================================

proc renderSymNav[R, E](r: R; vm: SymbolReferenceViewModel): E =
  let navEl = r.createElement("nav")
  r.setAttribute(navEl, "class", symNavClass)
  r.setAttribute(navEl, "aria-label", "Symbols")
  let list = r.createElement("ul")
  r.setAttribute(list, "class", symNavListClass)
  for e in vm.navEntries:
    let li = r.createElement("li")
    let a = r.createElement("a")
    r.setAttribute(a, "class", symNavLinkClass)
    r.setAttribute(a, "href", "#" & e.anchorId)
    r.setAttribute(a, symTargetAttr, e.anchorId)
    let kindSpan = r.createElement("span")
    r.setAttribute(kindSpan, "class", symNavKindClass)
    r.appendChild(kindSpan, r.createTextNode(e.kindLabel))
    r.appendChild(a, kindSpan)
    let nameSpan = r.createElement("span")
    r.setAttribute(nameSpan, "class", symNameClass)
    r.appendChild(nameSpan, r.createTextNode(e.displayName))
    r.appendChild(a, nameSpan)
    r.appendChild(li, a)
    r.appendChild(list, li)
  r.appendChild(navEl, list)
  navEl

proc renderSymEntry[R, E](r: R; sym: SymbolEntryViewModel): E =
  let section = r.createElement("section")
  r.setAttribute(section, "class", symEntryClass)
  r.setAttribute(section, "id", sym.anchorId)
  r.setAttribute(section, symAnchorAttr, sym.anchorId)

  let h2 = r.createElement("h2")
  r.setAttribute(h2, "class", symEntryTitleClass)
  let kindSpan = r.createElement("span")
  r.setAttribute(kindSpan, "class", symKindClass)
  r.appendChild(kindSpan, r.createTextNode(sym.kindLabel))
  r.appendChild(h2, kindSpan)
  let nameSpan = r.createElement("span")
  r.setAttribute(nameSpan, "class", symNameClass)
  r.appendChild(nameSpan, r.createTextNode(sym.displayName))
  r.appendChild(h2, nameSpan)
  r.appendChild(section, h2)

  let pre = r.createElement("pre")
  r.setAttribute(pre, "class", symSignatureClass)
  let code = r.createElement("code")
  r.setAttribute(code, "class", "language-nim")
  r.appendChild(code, r.createTextNode(sym.signature))
  r.appendChild(pre, code)
  r.appendChild(section, pre)

  if sym.pragmas.len > 0:
    let p = r.createElement("p")
    r.setAttribute(p, "class", symPragmasClass)
    r.appendChild(p, r.createTextNode("Pragmas: " & sym.pragmas.join(", ")))
    r.appendChild(section, p)

  if sym.docstring.len > 0:
    let doc = r.createElement("p")
    r.setAttribute(doc, "class", symDocClass)
    r.appendChild(doc, r.createTextNode(sym.docstring))
    r.appendChild(section, doc)
  section

proc renderSymbolReference*[R, E](r: R; vm: SymbolReferenceViewModel): E =
  let layout = r.createElement("div")
  r.setAttribute(layout, "class", symLayoutClass)
  if vm.errors.len > 0:
    let errBox = r.createElement("div")
    r.setAttribute(errBox, "class", symErrorClass)
    r.appendChild(errBox, r.createTextNode("This Nim source could not be fully parsed: " &
      vm.errors.join("; ")))
    r.appendChild(layout, errBox)
  r.appendChild(layout, renderSymNav[R, E](r, vm))
  let content = r.createElement("div")
  r.setAttribute(content, "class", symContentClass)
  if vm.moduleDoc.len > 0:
    let md = r.createElement("p")
    r.setAttribute(md, "class", symModuleDocClass)
    r.appendChild(md, r.createTextNode(vm.moduleDoc))
    r.appendChild(content, md)
  for sym in vm.symbols:
    r.appendChild(content, renderSymEntry[R, E](r, sym))
  r.appendChild(layout, content)
  layout

proc symNavHtml(vm: SymbolReferenceViewModel): string =
  result = "<nav class=\"" & symNavClass & "\" aria-label=\"Symbols\"><ul class=\"" &
    symNavListClass & "\">"
  for e in vm.navEntries:
    result.add "<li><a class=\"" & symNavLinkClass & "\" href=\"#" & escapeAttr(e.anchorId) &
      "\" " & symTargetAttr & "=\"" & escapeAttr(e.anchorId) & "\">" &
      "<span class=\"" & symNavKindClass & "\">" & escapeHtml(e.kindLabel) & "</span>" &
      "<span class=\"" & symNameClass & "\">" & escapeHtml(e.displayName) & "</span></a></li>"
  result.add "</ul></nav>"

proc symEntryHtml(sym: SymbolEntryViewModel): string =
  result = "<section class=\"" & symEntryClass & "\" id=\"" & escapeAttr(sym.anchorId) &
    "\" " & symAnchorAttr & "=\"" & escapeAttr(sym.anchorId) & "\">"
  result.add "<h2 class=\"" & symEntryTitleClass & "\">" &
    "<span class=\"" & symKindClass & "\">" & escapeHtml(sym.kindLabel) & "</span>" &
    "<span class=\"" & symNameClass & "\">" & escapeHtml(sym.displayName) & "</span></h2>"
  result.add "<pre class=\"" & symSignatureClass & "\"><code class=\"language-nim\">" &
    escapeHtml(sym.signature) & "</code></pre>"
  if sym.pragmas.len > 0:
    result.add "<p class=\"" & symPragmasClass & "\">Pragmas: " &
      escapeHtml(sym.pragmas.join(", ")) & "</p>"
  if sym.docstring.len > 0:
    result.add "<p class=\"" & symDocClass & "\">" & escapeHtml(sym.docstring) & "</p>"
  result.add "</section>"

proc renderSymbolReferenceHtml*(vm: SymbolReferenceViewModel): string =
  result = "<div class=\"" & symLayoutClass & "\">"
  if vm.errors.len > 0:
    result.add "<div class=\"" & symErrorClass & "\">This Nim source could not be fully parsed: " &
      escapeHtml(vm.errors.join("; ")) & "</div>"
  result.add symNavHtml(vm)
  result.add "<div class=\"" & symContentClass & "\">"
  if vm.moduleDoc.len > 0:
    result.add "<p class=\"" & symModuleDocClass & "\">" & escapeHtml(vm.moduleDoc) & "</p>"
  for sym in vm.symbols:
    result.add symEntryHtml(sym)
  result.add "</div>"
  result.add "</div>"

# ==========================================================================
# SOTA Multi-Language Reactive Renderer (`SymbolReferenceVM`)
# ==========================================================================

proc makeBadge[R, E](r: R; cls, label: string; titleAttr = ""): E =
  let span = r.createElement("span")
  r.setAttribute(span, "class", "docs-badge " & cls)
  if titleAttr.len > 0:
    r.setAttribute(span, "title", titleAttr)
  r.appendChild(span, r.createTextNode(label))
  span

proc badgeHtml(cls, label: string; titleAttr = ""): string =
  let tAttr = if titleAttr.len > 0: " title=\"" & escapeAttr(titleAttr) & "\"" else: ""
  "<span class=\"docs-badge " & cls & "\"" & tAttr & ">" & escapeHtml(label) & "</span>"

proc appendInlineCode[R, E](r: R; parent: E; text: string) =
  ## Renders inline backtick spans `` `code` `` and `` ``code`` `` as
  ## `<code class="docs-sym-inline-code">` while preserving plain text on unmatched backticks.
  var i = 0
  let n = text.len
  while i < n:
    let openPos = text.find('`', i)
    if openPos < 0:
      r.appendChild(parent, r.createTextNode(text[i .. ^1]))
      break
    let isDouble = openPos + 1 < n and text[openPos + 1] == '`'
    let delim = if isDouble: "``" else: "`"
    let contentStart = openPos + delim.len
    let closePos = text.find(delim, contentStart)
    if closePos < 0:
      r.appendChild(parent, r.createTextNode(text[i .. ^1]))
      break
    if openPos > i:
      r.appendChild(parent, r.createTextNode(text[i ..< openPos]))
    let inner = text[contentStart ..< closePos]
    if inner.len > 0:
      let codeEl = r.createElement("code")
      r.setAttribute(codeEl, "class", "docs-sym-inline-code docs-no-ligatures")
      r.appendChild(codeEl, r.createTextNode(inner))
      r.appendChild(parent, codeEl)
    i = closePos + delim.len

proc inlineCodeHtml(text: string): string =
  var i = 0
  let n = text.len
  while i < n:
    let openPos = text.find('`', i)
    if openPos < 0:
      result.add escapeHtml(text[i .. ^1])
      break
    let isDouble = openPos + 1 < n and text[openPos + 1] == '`'
    let delim = if isDouble: "``" else: "`"
    let contentStart = openPos + delim.len
    let closePos = text.find(delim, contentStart)
    if closePos < 0:
      result.add escapeHtml(text[i .. ^1])
      break
    if openPos > i:
      result.add escapeHtml(text[i ..< openPos])
    let inner = text[contentStart ..< closePos]
    if inner.len > 0:
      result.add "<code class=\"docs-sym-inline-code docs-no-ligatures\">" &
        escapeHtml(inner) & "</code>"
    i = closePos + delim.len

proc appendSigTokens[R, E](r: R; parent: E; tokens: seq[SignatureToken]) =
  for tok in tokens:
    if tok.kind == stkWhitespace:
      r.appendChild(parent, r.createTextNode(tok.text))
    elif tok.kind == stkTypeRef and tok.resolvedHref.len > 0:
      let safe = safeDocUrl(tok.resolvedHref)
      if safe.len > 0:
        let a = r.createElement("a")
        r.setAttribute(a, "class", "docs-sym-type-link " & sigTokenCssClass(tok.kind))
        r.setAttribute(a, "href", safe)
        r.appendChild(a, r.createTextNode(tok.text))
        r.appendChild(parent, a)
      else:
        let sp = r.createElement("span")
        r.setAttribute(sp, "class", sigTokenCssClass(tok.kind))
        r.appendChild(sp, r.createTextNode(tok.text))
        r.appendChild(parent, sp)
    else:
      let cls = sigTokenCssClass(tok.kind)
      if cls.len > 0:
        let sp = r.createElement("span")
        r.setAttribute(sp, "class", cls)
        r.appendChild(sp, r.createTextNode(tok.text))
        r.appendChild(parent, sp)
      else:
        r.appendChild(parent, r.createTextNode(tok.text))

proc sigTokensHtml(tokens: seq[SignatureToken]): string =
  for tok in tokens:
    if tok.kind == stkWhitespace:
      result.add escapeHtml(tok.text)
    elif tok.kind == stkTypeRef and tok.resolvedHref.len > 0:
      let safe = safeDocUrl(tok.resolvedHref)
      if safe.len > 0:
        result.add "<a class=\"docs-sym-type-link " & sigTokenCssClass(tok.kind) &
          "\" href=\"" & escapeAttr(safe) & "\">" & escapeHtml(tok.text) & "</a>"
      else:
        result.add "<span class=\"" & sigTokenCssClass(tok.kind) & "\">" &
          escapeHtml(tok.text) & "</span>"
    else:
      let cls = sigTokenCssClass(tok.kind)
      if cls.len > 0:
        result.add "<span class=\"" & cls & "\">" & escapeHtml(tok.text) & "</span>"
      else:
        result.add escapeHtml(tok.text)

proc renderRichSymNav[R, E](r: R; vm: SymbolReferenceVM; groups: seq[SymbolNavGroup];
                            sidebarExtras: proc(nav: E) = nil): E =
  let nav = r.createElement("nav")
  r.setAttribute(nav, "class", "docs-ref-nav " & symNavClass)
  r.setAttribute(nav, "aria-label", "Module symbols")

  let hdr = r.createElement("div")
  r.setAttribute(hdr, "class", "docs-ref-nav-header")
  let t = r.createElement("span")
  r.setAttribute(t, "class", "docs-ref-nav-title docs-no-ligatures")
  r.appendChild(t, r.createTextNode(vm.title()))
  r.appendChild(hdr, t)
  r.appendChild(hdr, makeBadge[R, E](r, "docs-badge-dir-c2s", langLabel(vm.module.lang)))
  r.appendChild(nav, hdr)

  let search = r.createElement("input")
  r.setAttribute(search, "type", "search")
  r.setAttribute(search, "class", "docs-ref-search docs-sym-search")
  r.setAttribute(search, "placeholder", "Filter symbols, fn:, A -> B")
  r.setAttribute(search, "aria-label", "Search library symbols")
  r.setAttribute(search, "value", vm.searchQuery.val)
  r.appendChild(nav, search)

  for grp in groups:
    let sec = r.createElement("div")
    r.setAttribute(sec, "class", "docs-sym-nav-group")
    let gh = r.createElement("div")
    r.setAttribute(gh, "class", "docs-sym-nav-group-title")
    r.appendChild(gh, r.createTextNode(grp.title))
    r.appendChild(sec, gh)

    let ul = r.createElement("ul")
    r.setAttribute(ul, "class", symNavListClass)
    for cl in grp.clusters:
      let li = r.createElement("li")
      let a = r.createElement("a")
      r.setAttribute(a, "class", symNavLinkClass)
      r.setAttribute(a, "href", "#" & cl.primaryAnchorId)
      r.setAttribute(a, symTargetAttr, cl.primaryAnchorId)
      if cl.primaryAnchorId == vm.activeSymbolAnchor.val:
        r.setAttribute(a, "aria-current", "location")
      let kSp = r.createElement("span")
      r.setAttribute(kSp, "class", symNavKindClass)
      r.appendChild(kSp, r.createTextNode(cl.kindLabel))
      r.appendChild(a, kSp)
      let nSp = r.createElement("span")
      r.setAttribute(nSp, "class", symNameClass & " docs-no-ligatures")
      r.setAttribute(nSp, "title", cl.displayName)
      r.appendChild(nSp, r.createTextNode(cl.displayName))
      r.appendChild(a, nSp)
      if cl.overloadCount > 1:
        r.appendChild(a, makeBadge[R, E](r, "docs-badge-optional docs-tabular docs-badge-compact",
          "×" & $cl.overloadCount, $cl.overloadCount & " overloads"))
      r.appendChild(li, a)
      r.appendChild(ul, li)
    r.appendChild(sec, ul)
    r.appendChild(nav, sec)
  if sidebarExtras != nil:
    sidebarExtras(nav)
  nav

proc renderRichSymEntry[R, E](r: R; vm: SymbolReferenceVM; sym: SymbolItem): E =
  let sec = r.createElement("section")
  r.setAttribute(sec, "class", symEntryClass)
  r.setAttribute(sec, "id", sym.anchorId)
  r.setAttribute(sec, symAnchorAttr, sym.anchorId)

  let head = r.createElement("div")
  r.setAttribute(head, "class", "docs-sym-card-head")
  let h2 = r.createElement("h2")
  r.setAttribute(h2, "class", symEntryTitleClass)
  r.appendChild(h2, makeBadge[R, E](r, "docs-badge-dir-c2s", sym.kindLabel.toUpperAscii()))
  let nSp = r.createElement("span")
  r.setAttribute(nSp, "class", symNameClass & " docs-no-ligatures")
  r.appendChild(nSp, r.createTextNode(sym.displayName))
  r.appendChild(h2, nSp)
  for b in sym.badges:
    r.appendChild(h2, makeBadge[R, E](r, badgeCssClass(b), badgeLabel(b)))
  r.appendChild(head, h2)

  let tools = r.createElement("div")
  r.setAttribute(tools, "class", "docs-sym-card-tools")
  let perm = r.createElement("a")
  r.setAttribute(perm, "class", "docs-sym-anchor-link")
  r.setAttribute(perm, "href", "#" & sym.anchorId)
  r.setAttribute(perm, "aria-label", "Permalink to " & sym.displayName)
  r.appendChild(perm, r.createTextNode("#"))
  r.appendChild(tools, perm)
  if sym.source.repoUrl.len > 0:
    let safeRepo = safeDocUrl(sym.source.repoUrl)
    if safeRepo.len > 0:
      let ext = r.createElement("a")
      r.setAttribute(ext, "class", "docs-sym-repo-link")
      r.setAttribute(ext, "href", safeRepo)
      r.setAttribute(ext, "target", "_blank")
      r.setAttribute(ext, "rel", "noopener")
      r.appendChild(ext, r.createTextNode("Source ↗"))
      r.appendChild(tools, ext)
  r.appendChild(head, tools)
  r.appendChild(sec, head)

  # Hyperlinked syntax-highlighted signature block
  let pre = r.createElement("pre")
  r.setAttribute(pre, "class", symSignatureClass)
  let code = r.createElement("code")
  r.setAttribute(code, "class", "language-" & langFence(sym.lang) & " docs-no-ligatures")
  if sym.signatureTokens.len > 0:
    appendSigTokens[R, E](r, code, sym.signatureTokens)
  else:
    r.appendChild(code, r.createTextNode(sym.signature))
  r.appendChild(pre, code)
  r.appendChild(sec, pre)

  if sym.docstringMd.len > 0:
    let doc = r.createElement("p")
    r.setAttribute(doc, "class", symDocClass)
    appendInlineCode[R, E](r, doc, sym.docstringMd)
    r.appendChild(sec, doc)

  # Parameters table
  if sym.params.len > 0:
    let h3 = r.createElement("h3")
    r.setAttribute(h3, "class", "docs-ref-subheading")
    r.appendChild(h3, r.createTextNode("Parameters"))
    r.appendChild(sec, h3)
    let scroller = r.createElement("div")
    r.setAttribute(scroller, "class", "docs-ref-table-wrap")
    let tbl = r.createElement("table")
    r.setAttribute(tbl, "class", "docs-ref-table docs-sym-param-table")
    let thead = r.createElement("thead")
    let htr = r.createElement("tr")
    for h in ["Parameter", "Type", "Default", "Description"]:
      let th = r.createElement("th")
      r.appendChild(th, r.createTextNode(h))
      r.appendChild(htr, th)
    r.appendChild(thead, htr)
    r.appendChild(tbl, thead)
    let tbody = r.createElement("tbody")
    for p in sym.params:
      let tr = r.createElement("tr")
      let tdN = r.createElement("td")
      r.setAttribute(tdN, "class", "docs-mono")
      r.appendChild(tdN, r.createTextNode(p.name))
      r.appendChild(tr, tdN)
      let tdT = r.createElement("td")
      r.setAttribute(tdT, "class", "docs-mono docs-no-ligatures")
      appendSigTokens[R, E](r, tdT, p.typeTokens)
      r.appendChild(tr, tdT)
      let tdD = r.createElement("td")
      r.setAttribute(tdD, "class", "docs-mono")
      r.appendChild(tdD, r.createTextNode(if p.defaultVal.len > 0: p.defaultVal else: "—"))
      r.appendChild(tr, tdD)
      let tdDesc = r.createElement("td")
      if p.description.len > 0:
        appendInlineCode[R, E](r, tdDesc, p.description)
      else:
        r.appendChild(tdDesc, r.createTextNode("—"))
      r.appendChild(tr, tdDesc)
      r.appendChild(tbody, tr)
    r.appendChild(tbl, tbody)
    r.appendChild(scroller, tbl)
    r.appendChild(sec, scroller)

  # Return & Raises
  var plainRaises: seq[string] = @[]
  var detailedRaises: seq[tuple[exc, desc: string]] = @[]
  for err in sym.raisesOrErrors:
    let sep = err.find(": ")
    if sep > 0:
      detailedRaises.add (err[0 ..< sep].strip(), err[sep + 2 .. ^1].strip())
    else:
      plainRaises.add err

  if sym.returnTokens.len > 0 or sym.returnDoc.len > 0 or plainRaises.len > 0:
    let meta = r.createElement("div")
    r.setAttribute(meta, "class", "docs-sym-return-row")
    if sym.returnTokens.len > 0 or sym.returnDoc.len > 0:
      let rLbl = r.createElement("span")
      r.setAttribute(rLbl, "class", "docs-sym-meta-label")
      r.appendChild(rLbl, r.createTextNode("Returns: "))
      r.appendChild(meta, rLbl)
      if sym.returnTokens.len > 0:
        let rCode = r.createElement("code")
        r.setAttribute(rCode, "class", "docs-no-ligatures")
        appendSigTokens[R, E](r, rCode, sym.returnTokens)
        r.appendChild(meta, rCode)
      if sym.returnDoc.len > 0:
        let rDesc = r.createElement("span")
        r.setAttribute(rDesc, "class", "docs-sym-return-desc")
        if sym.returnTokens.len > 0:
          r.appendChild(rDesc, r.createTextNode(" — "))
        appendInlineCode[R, E](r, rDesc, sym.returnDoc)
        r.appendChild(meta, rDesc)
    for err in plainRaises:
      r.appendChild(meta, makeBadge[R, E](r, "docs-badge-experimental", err))
    r.appendChild(sec, meta)

  if detailedRaises.len > 0:
    let h3 = r.createElement("h3")
    r.setAttribute(h3, "class", "docs-ref-subheading")
    r.appendChild(h3, r.createTextNode("Raises"))
    r.appendChild(sec, h3)
    let ul = r.createElement("ul")
    r.setAttribute(ul, "class", "docs-sym-raises-list")
    for item in detailedRaises:
      let li = r.createElement("li")
      r.setAttribute(li, "class", "docs-sym-raises-item")
      r.appendChild(li, makeBadge[R, E](r, "docs-badge-experimental docs-no-ligatures", item.exc))
      let dSp = r.createElement("span")
      r.setAttribute(dSp, "class", "docs-sym-raises-desc")
      appendInlineCode[R, E](r, dSp, item.desc)
      r.appendChild(li, dSp)
      r.appendChild(ul, li)
    r.appendChild(sec, ul)

  # Inline collapsible source snippet (<details> zero-JS fallback)
  if sym.source.code.len > 0:
    let det = r.createElement("details")
    r.setAttribute(det, "class", "docs-sym-source")
    r.setAttribute(det, "data-sym-source", sym.anchorId)
    if sym.anchorId in vm.expandedSourceIds.val:
      r.setAttribute(det, "open", "open")
    let sum = r.createElement("summary")
    r.setAttribute(sum, "class", "docs-sym-source-summary")
    let locTxt =
      if sym.source.filePath.len > 0 and sym.source.startLine > 0:
        "View source (" & sym.source.filePath & ":" & $sym.source.startLine & ")"
      else: "View source"
    r.appendChild(sum, r.createTextNode(locTxt))
    r.appendChild(det, sum)
    let sPre = r.createElement("pre")
    r.setAttribute(sPre, "class", "docs-ref-code-pre")
    let sCode = r.createElement("code")
    r.setAttribute(sCode, "class", "language-" & langFence(sym.lang))
    r.appendChild(sCode, r.createTextNode(sym.source.code))
    r.appendChild(sPre, sCode)
    r.appendChild(det, sPre)
    r.appendChild(sec, det)

  # Mentioned In backlinks
  if sym.mentionedIn.len > 0:
    let mBox = r.createElement("div")
    r.setAttribute(mBox, "class", "docs-sym-mentions")
    let mLbl = r.createElement("span")
    r.setAttribute(mLbl, "class", "docs-sym-meta-label")
    r.appendChild(mLbl, r.createTextNode("Mentioned in: "))
    r.appendChild(mBox, mLbl)
    for m in sym.mentionedIn:
      let safe = safeDocUrl(m.routePath)
      if safe.len > 0:
        let a = r.createElement("a")
        r.setAttribute(a, "class", "docs-sym-mention-chip")
        r.setAttribute(a, "href", safe)
        let txt = if m.sectionTitle.len > 0: m.pageTitle & " · " & m.sectionTitle else: m.pageTitle
        r.appendChild(a, r.createTextNode(txt))
        r.appendChild(mBox, a)
    r.appendChild(sec, mBox)

  sec

proc renderSymbolReference*[R, E](r: R; vm: SymbolReferenceVM;
                                  sidebarExtras: proc(nav: E) = nil): E =
  let groups = vm.navGroups.val
  let syms = vm.visibleSymbols.val

  let layout = r.createElement("div")
  r.setAttribute(layout, "class", symRichLayoutClass)
  r.setAttribute(layout, "data-ref-kind", "symbol")
  if vm.errors.len > 0:
    let errBox = r.createElement("div")
    r.setAttribute(errBox, "class", symErrorClass)
    r.appendChild(errBox, r.createTextNode("This symbol artifact could not be fully parsed: " &
      vm.errors.join("; ")))
    r.appendChild(layout, errBox)

  r.appendChild(layout, renderRichSymNav[R, E](r, vm, groups, sidebarExtras))

  let content = r.createElement("div")
  r.setAttribute(content, "class", "docs-ref-main " & symContentClass)
  let modHead = r.createElement("header")
  r.setAttribute(modHead, "class", "docs-sym-module-head")
  let modTitle = r.createElement("h1")
  r.setAttribute(modTitle, "class", "docs-sym-module-title docs-no-ligatures")
  r.appendChild(modTitle, r.createTextNode(vm.title()))
  r.appendChild(modHead, modTitle)
  r.appendChild(modHead, makeBadge[R, E](r, "docs-badge-dir-c2s", langLabel(vm.module.lang)))
  r.appendChild(content, modHead)
  if vm.module.moduleDocMd.len > 0:
    let md = r.createElement("p")
    r.setAttribute(md, "class", symModuleDocClass)
    appendInlineCode[R, E](r, md, vm.module.moduleDocMd)
    r.appendChild(content, md)

  for sym in syms:
    r.appendChild(content, renderRichSymEntry[R, E](r, vm, sym))

  if vm.module.traitImpls.len > 0:
    let tiSec = r.createElement("section")
    r.setAttribute(tiSec, "class", "docs-sym-trait-impls")
    let h2 = r.createElement("h2")
    r.setAttribute(h2, "class", "docs-ref-section-title")
    r.appendChild(h2, r.createTextNode("Trait & Protocol Implementations"))
    r.appendChild(tiSec, h2)
    for ti in vm.module.traitImpls:
      let det = r.createElement("details")
      r.setAttribute(det, "class", "docs-sym-trait-block")
      let key = ti.traitName & ":" & ti.forType
      if key in vm.expandedTraitImpls.val: r.setAttribute(det, "open", "open")
      let sum = r.createElement("summary")
      r.setAttribute(sum, "class", "docs-sym-trait-summary docs-no-ligatures")
      r.appendChild(sum, r.createTextNode("impl " & ti.traitName & " for " & ti.forType))
      r.appendChild(det, sum)
      let ul = r.createElement("ul")
      r.setAttribute(ul, "class", "docs-sym-trait-methods")
      for mAnchor in ti.methods:
        let li = r.createElement("li")
        let a = r.createElement("a")
        r.setAttribute(a, "href", "#" & mAnchor)
        r.appendChild(a, r.createTextNode(mAnchor))
        r.appendChild(li, a)
        r.appendChild(ul, li)
      r.appendChild(det, ul)
      r.appendChild(tiSec, det)
    r.appendChild(content, tiSec)

  r.appendChild(layout, content)
  layout

# --- SSR string mode for `SymbolReferenceVM` (byte-for-byte identical) ----

proc richSymNavHtml(vm: SymbolReferenceVM; groups: seq[SymbolNavGroup];
                    sidebarExtrasHtml = ""): string =
  result = "<nav class=\"docs-ref-nav " & symNavClass & "\" aria-label=\"Module symbols\">" &
    "<div class=\"docs-ref-nav-header\"><span class=\"docs-ref-nav-title docs-no-ligatures\">" &
    escapeHtml(vm.title()) & "</span>" &
    badgeHtml("docs-badge-dir-c2s", langLabel(vm.module.lang)) & "</div>" &
    "<input type=\"search\" class=\"docs-ref-search docs-sym-search\" placeholder=\"" &
    escapeAttr("Filter symbols, fn:, A -> B") & "\" aria-label=\"Search library symbols\" value=\"" &
    escapeAttr(vm.searchQuery.val) & "\" />"
  for grp in groups:
    result.add "<div class=\"docs-sym-nav-group\"><div class=\"docs-sym-nav-group-title\">" &
      escapeHtml(grp.title) & "</div><ul class=\"" & symNavListClass & "\">"
    for cl in grp.clusters:
      let curAttr = if cl.primaryAnchorId == vm.activeSymbolAnchor.val: " aria-current=\"location\"" else: ""
      result.add "<li><a class=\"" & symNavLinkClass & "\" href=\"#" & escapeAttr(cl.primaryAnchorId) &
        "\" " & symTargetAttr & "=\"" & escapeAttr(cl.primaryAnchorId) & "\"" & curAttr & ">" &
        "<span class=\"" & symNavKindClass & "\">" & escapeHtml(cl.kindLabel) & "</span>" &
        "<span class=\"" & symNameClass & " docs-no-ligatures\" title=\"" &
        escapeAttr(cl.displayName) & "\">" & escapeHtml(cl.displayName) & "</span>"
      if cl.overloadCount > 1:
        result.add badgeHtml("docs-badge-optional docs-tabular docs-badge-compact",
          "×" & $cl.overloadCount, $cl.overloadCount & " overloads")
      result.add "</a></li>"
    result.add "</ul></div>"
  result.add sidebarExtrasHtml & "</nav>"

proc richSymEntryHtml(vm: SymbolReferenceVM; sym: SymbolItem): string =
  result = "<section class=\"" & symEntryClass & "\" id=\"" & escapeAttr(sym.anchorId) &
    "\" " & symAnchorAttr & "=\"" & escapeAttr(sym.anchorId) & "\">"
  result.add "<div class=\"docs-sym-card-head\"><h2 class=\"" & symEntryTitleClass & "\">" &
    badgeHtml("docs-badge-dir-c2s", sym.kindLabel.toUpperAscii()) &
    "<span class=\"" & symNameClass & " docs-no-ligatures\">" & escapeHtml(sym.displayName) & "</span>"
  for b in sym.badges:
    result.add badgeHtml(badgeCssClass(b), badgeLabel(b))
  result.add "</h2><div class=\"docs-sym-card-tools\">" &
    "<a class=\"docs-sym-anchor-link\" href=\"#" & escapeAttr(sym.anchorId) &
    "\" aria-label=\"" & escapeAttr("Permalink to " & sym.displayName) & "\">#</a>"
  if sym.source.repoUrl.len > 0:
    let safeRepo = safeDocUrl(sym.source.repoUrl)
    if safeRepo.len > 0:
      result.add "<a class=\"docs-sym-repo-link\" href=\"" & escapeAttr(safeRepo) &
        "\" target=\"_blank\" rel=\"noopener\">Source ↗</a>"
  result.add "</div></div>"

  result.add "<pre class=\"" & symSignatureClass & "\"><code class=\"language-" &
    escapeAttr(langFence(sym.lang)) & " docs-no-ligatures\">" &
    (if sym.signatureTokens.len > 0: sigTokensHtml(sym.signatureTokens) else: escapeHtml(sym.signature)) &
    "</code></pre>"

  if sym.docstringMd.len > 0:
    result.add "<p class=\"" & symDocClass & "\">" & inlineCodeHtml(sym.docstringMd) & "</p>"

  if sym.params.len > 0:
    result.add "<h3 class=\"docs-ref-subheading\">Parameters</h3><div class=\"docs-ref-table-wrap\">" &
      "<table class=\"docs-ref-table docs-sym-param-table\"><thead><tr><th>Parameter</th><th>Type</th><th>Default</th><th>Description</th></tr></thead><tbody>"
    for p in sym.params:
      result.add "<tr><td class=\"docs-mono\">" & escapeHtml(p.name) &
        "</td><td class=\"docs-mono docs-no-ligatures\">" & sigTokensHtml(p.typeTokens) &
        "</td><td class=\"docs-mono\">" & escapeHtml(if p.defaultVal.len > 0: p.defaultVal else: "—") &
        "</td><td>" & (if p.description.len > 0: inlineCodeHtml(p.description) else: "—") & "</td></tr>"
    result.add "</tbody></table></div>"

  var plainRaises: seq[string] = @[]
  var detailedRaises: seq[tuple[exc, desc: string]] = @[]
  for err in sym.raisesOrErrors:
    let sep = err.find(": ")
    if sep > 0:
      detailedRaises.add (err[0 ..< sep].strip(), err[sep + 2 .. ^1].strip())
    else:
      plainRaises.add err

  if sym.returnTokens.len > 0 or sym.returnDoc.len > 0 or plainRaises.len > 0:
    result.add "<div class=\"docs-sym-return-row\">"
    if sym.returnTokens.len > 0 or sym.returnDoc.len > 0:
      result.add "<span class=\"docs-sym-meta-label\">Returns: </span>"
      if sym.returnTokens.len > 0:
        result.add "<code class=\"docs-no-ligatures\">" & sigTokensHtml(sym.returnTokens) & "</code>"
      if sym.returnDoc.len > 0:
        let sepTxt = if sym.returnTokens.len > 0: " — " else: ""
        result.add "<span class=\"docs-sym-return-desc\">" & sepTxt &
          inlineCodeHtml(sym.returnDoc) & "</span>"
    for err in plainRaises:
      result.add badgeHtml("docs-badge-experimental", err)
    result.add "</div>"

  if detailedRaises.len > 0:
    result.add "<h3 class=\"docs-ref-subheading\">Raises</h3><ul class=\"docs-sym-raises-list\">"
    for item in detailedRaises:
      result.add "<li class=\"docs-sym-raises-item\">" &
        badgeHtml("docs-badge-experimental docs-no-ligatures", item.exc) &
        "<span class=\"docs-sym-raises-desc\">" & inlineCodeHtml(item.desc) & "</span></li>"
    result.add "</ul>"

  if sym.source.code.len > 0:
    let openAttr = if sym.anchorId in vm.expandedSourceIds.val: " open=\"open\"" else: ""
    let locTxt =
      if sym.source.filePath.len > 0 and sym.source.startLine > 0:
        "View source (" & sym.source.filePath & ":" & $sym.source.startLine & ")"
      else: "View source"
    result.add "<details class=\"docs-sym-source\" data-sym-source=\"" & escapeAttr(sym.anchorId) &
      "\"" & openAttr & "><summary class=\"docs-sym-source-summary\">" & escapeHtml(locTxt) &
      "</summary><pre class=\"docs-ref-code-pre\"><code class=\"language-" &
      escapeAttr(langFence(sym.lang)) & "\">" & escapeHtml(sym.source.code) & "</code></pre></details>"

  if sym.mentionedIn.len > 0:
    result.add "<div class=\"docs-sym-mentions\"><span class=\"docs-sym-meta-label\">Mentioned in: </span>"
    for m in sym.mentionedIn:
      let safe = safeDocUrl(m.routePath)
      if safe.len > 0:
        let txt = if m.sectionTitle.len > 0: m.pageTitle & " · " & m.sectionTitle else: m.pageTitle
        result.add "<a class=\"docs-sym-mention-chip\" href=\"" & escapeAttr(safe) & "\">" &
          escapeHtml(txt) & "</a>"
    result.add "</div>"
  result.add "</section>"

proc renderSymbolReferenceHtml*(vm: SymbolReferenceVM; sidebarExtrasHtml = ""): string =
  let groups = vm.navGroups.val
  let syms = vm.visibleSymbols.val
  result = "<div class=\"" & symRichLayoutClass & "\" data-ref-kind=\"symbol\">"
  if vm.errors.len > 0:
    result.add "<div class=\"" & symErrorClass & "\">This symbol artifact could not be fully parsed: " &
      escapeHtml(vm.errors.join("; ")) & "</div>"
  result.add richSymNavHtml(vm, groups, sidebarExtrasHtml)
  result.add "<div class=\"docs-ref-main " & symContentClass & "\">"
  result.add "<header class=\"docs-sym-module-head\"><h1 class=\"docs-sym-module-title docs-no-ligatures\">" &
    escapeHtml(vm.title()) & "</h1>" & badgeHtml("docs-badge-dir-c2s", langLabel(vm.module.lang)) & "</header>"
  if vm.module.moduleDocMd.len > 0:
    result.add "<p class=\"" & symModuleDocClass & "\">" & inlineCodeHtml(vm.module.moduleDocMd) & "</p>"
  for sym in syms:
    result.add richSymEntryHtml(vm, sym)
  if vm.module.traitImpls.len > 0:
    result.add "<section class=\"docs-sym-trait-impls\"><h2 class=\"docs-ref-section-title\">Trait &amp; Protocol Implementations</h2>"
    for ti in vm.module.traitImpls:
      let key = ti.traitName & ":" & ti.forType
      let openAttr = if key in vm.expandedTraitImpls.val: " open=\"open\"" else: ""
      result.add "<details class=\"docs-sym-trait-block\"" & openAttr &
        "><summary class=\"docs-sym-trait-summary docs-no-ligatures\">" &
        escapeHtml("impl " & ti.traitName & " for " & ti.forType) &
        "</summary><ul class=\"docs-sym-trait-methods\">"
      for mAnchor in ti.methods:
        result.add "<li><a href=\"#" & escapeAttr(mAnchor) & "\">" & escapeHtml(mAnchor) & "</a></li>"
      result.add "</ul></details>"
    result.add "</section>"
  result.add "</div></div>"
