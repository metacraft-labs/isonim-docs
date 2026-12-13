## isonim-docs Layer 2 — Shared interactive JSON Schema tree component
## (`schema_tree.nim`), rendering `schema_tree_vm.SchemaTreeViewModel` with
## byte-for-byte SSR/DOM parity and semantic `<details>` zero-JS fallback.
##
## Used by both `components/rpc_reference.nim` and `components/api_reference.nim`.

import std/strutils
import isonim/ssr/escape
import ../core/schema_tree_vm
import ../core/url_safety

const
  schemaTreeClass* = "docs-schema-tree"
  schemaTreeHeaderClass* = "docs-schema-header"
  schemaTreeTitleClass* = "docs-schema-title"
  schemaTreeTypeClass* = "docs-schema-type"
  schemaTreeDescClass* = "docs-schema-desc"
  schemaTreeNoteClass* = "docs-schema-note"
  schemaUnionBarClass* = "docs-schema-union-bar"
  schemaUnionKindClass* = "docs-schema-union-kind"
  schemaUnionTabsClass* = "docs-schema-union-tabs"
  schemaUnionTabClass* = "docs-schema-union-tab"
  schemaDiscClass* = "docs-schema-discriminator"
  schemaRowsClass* = "docs-schema-rows"
  schemaRowClass* = "docs-schema-row"
  schemaRowHeadClass* = "docs-schema-row-head"
  schemaRowNameClass* = "docs-schema-prop-name"
  schemaRowTypeClass* = "docs-schema-prop-type"
  schemaRowDescClass* = "docs-schema-prop-desc"
  schemaConstraintsClass* = "docs-schema-constraints"
  schemaConstraintChipClass* = "docs-schema-chip"
  schemaDetailsClass* = "docs-schema-details"
  schemaSummaryClass* = "docs-schema-summary"
  schemaCycleLinkClass* = "docs-schema-cycle-link"

# --- Shared inline-code prose helper (SSR/DOM byte-identical) -------------

proc appendInlineCode*[R, E](r: R; parent: E; text: string) =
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

proc inlineCodeHtml*(text: string): string =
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

# --- Tree mode (MockRenderer / browser DOM) -------------------------------

proc renderBadge[R, E](r: R; cls, label: string): E =
  let span = r.createElement("span")
  r.setAttribute(span, "class", "docs-badge " & cls)
  r.appendChild(span, r.createTextNode(label))
  span

proc renderUnionBar[R, E](r: R; path, unionKind, discProp: string;
                          tabs: seq[SchemaTreeUnionTab]): E =
  let bar = r.createElement("div")
  r.setAttribute(bar, "class", schemaUnionBarClass)
  let kindBadge = r.createElement("span")
  r.setAttribute(kindBadge, "class", schemaUnionKindClass)
  r.appendChild(kindBadge, r.createTextNode(unionKind))
  r.appendChild(bar, kindBadge)

  if discProp.len > 0:
    let disc = r.createElement("span")
    r.setAttribute(disc, "class", schemaDiscClass)
    r.appendChild(disc, r.createTextNode("discriminator: " & discProp))
    r.appendChild(bar, disc)

  let tablist = r.createElement("div")
  r.setAttribute(tablist, "class", schemaUnionTabsClass)
  r.setAttribute(tablist, "role", "tablist")
  r.setAttribute(tablist, "data-schema-union-path", path)
  for t in tabs:
    let btn = r.createElement("button")
    r.setAttribute(btn, "type", "button")
    r.setAttribute(btn, "class", schemaUnionTabClass)
    r.setAttribute(btn, "role", "tab")
    r.setAttribute(btn, "aria-selected", (if t.selected: "true" else: "false"))
    r.setAttribute(btn, "tabindex", (if t.selected: "0" else: "-1"))
    r.setAttribute(btn, "data-schema-union-path", path)
    r.setAttribute(btn, "data-schema-branch", $t.index)
    r.appendChild(btn, r.createTextNode(t.label))
    r.appendChild(tablist, btn)
  r.appendChild(bar, tablist)
  bar

proc renderSchemaRow[R, E](r: R; row: SchemaTreeRow): E =
  let item = r.createElement("div")
  r.setAttribute(item, "class", schemaRowClass)
  r.setAttribute(item, "data-schema-path", row.path)
  r.setAttribute(item, "data-schema-depth", $row.depth)

  let head = r.createElement("div")
  r.setAttribute(head, "class", schemaRowHeadClass)

  let nameEl = r.createElement("code")
  r.setAttribute(nameEl, "class", schemaRowNameClass)
  r.appendChild(nameEl, r.createTextNode(row.name))
  r.appendChild(head, nameEl)

  let typeEl = r.createElement("span")
  r.setAttribute(typeEl, "class", schemaRowTypeClass)
  r.appendChild(typeEl, r.createTextNode(row.typeLabel))
  r.appendChild(head, typeEl)

  if row.required:
    r.appendChild(head, renderBadge[R, E](r, "docs-badge-required", "REQUIRED"))
  else:
    r.appendChild(head, renderBadge[R, E](r, "docs-badge-optional", "OPTIONAL"))
  if row.deprecated:
    r.appendChild(head, renderBadge[R, E](r, "docs-badge-deprecated", "DEPRECATED"))
  if row.readOnly:
    r.appendChild(head, renderBadge[R, E](r, "docs-badge-optional", "READ-ONLY"))
  if row.writeOnly:
    r.appendChild(head, renderBadge[R, E](r, "docs-badge-optional", "WRITE-ONLY"))

  if row.cycleTargetHref.len > 0:
    let safe = safeDocUrl(row.cycleTargetHref)
    if safe.len > 0:
      let a = r.createElement("a")
      r.setAttribute(a, "class", schemaCycleLinkClass)
      r.setAttribute(a, "href", safe)
      r.appendChild(a, r.createTextNode("↺ definition"))
      r.appendChild(head, a)

  r.appendChild(item, head)

  if row.description.len > 0:
    let desc = r.createElement("p")
    r.setAttribute(desc, "class", schemaRowDescClass)
    appendInlineCode[R, E](r, desc, row.description)
    r.appendChild(item, desc)

  if row.constraintChips.len > 0 or row.defaultJson.len > 0 or row.exampleJson.len > 0:
    let chips = r.createElement("div")
    r.setAttribute(chips, "class", schemaConstraintsClass)
    if row.defaultJson.len > 0:
      let ch = r.createElement("span")
      r.setAttribute(ch, "class", schemaConstraintChipClass)
      r.appendChild(ch, r.createTextNode("default: " & row.defaultJson))
      r.appendChild(chips, ch)
    if row.exampleJson.len > 0:
      let ch = r.createElement("span")
      r.setAttribute(ch, "class", schemaConstraintChipClass)
      r.appendChild(ch, r.createTextNode("example: " & row.exampleJson))
      r.appendChild(chips, ch)
    for c in row.constraintChips:
      let ch = r.createElement("span")
      r.setAttribute(ch, "class", schemaConstraintChipClass)
      r.appendChild(ch, r.createTextNode(c))
      r.appendChild(chips, ch)
    r.appendChild(item, chips)

  if row.unionTabs.len > 0:
    r.appendChild(item, renderUnionBar[R, E](r, row.path, row.unionKind,
      row.discriminatorProp, row.unionTabs))

  if row.expandable and row.children.len > 0:
    let details = r.createElement("details")
    r.setAttribute(details, "class", schemaDetailsClass)
    if row.expanded:
      r.setAttribute(details, "open", "open")
    let summary = r.createElement("summary")
    r.setAttribute(summary, "class", schemaSummaryClass)
    r.appendChild(summary, r.createTextNode(
      "Show properties (" & $row.children.len & ")"))
    r.appendChild(details, summary)
    let nested = r.createElement("div")
    r.setAttribute(nested, "class", schemaRowsClass)
    for child in row.children:
      r.appendChild(nested, renderSchemaRow[R, E](r, child))
    r.appendChild(details, nested)
    r.appendChild(item, details)

  item

proc renderSchemaTree*[R, E](r: R; vm: SchemaTreeViewModel): E =
  let root = r.createElement("div")
  r.setAttribute(root, "class", schemaTreeClass)
  r.setAttribute(root, "data-schema-root", vm.rootPath)

  let header = r.createElement("div")
  r.setAttribute(header, "class", schemaTreeHeaderClass)
  let titleEl = r.createElement("span")
  r.setAttribute(titleEl, "class", schemaTreeTitleClass)
  r.appendChild(titleEl, r.createTextNode(vm.title))
  r.appendChild(header, titleEl)
  let typeEl = r.createElement("span")
  r.setAttribute(typeEl, "class", schemaTreeTypeClass)
  r.appendChild(typeEl, r.createTextNode(vm.typeLabel))
  r.appendChild(header, typeEl)
  r.appendChild(root, header)

  if vm.description.len > 0:
    let desc = r.createElement("p")
    r.setAttribute(desc, "class", schemaTreeDescClass)
    r.appendChild(desc, r.createTextNode(vm.description))
    r.appendChild(root, desc)

  if vm.additionalPropsNote.len > 0:
    let note = r.createElement("p")
    r.setAttribute(note, "class", schemaTreeNoteClass)
    r.appendChild(note, r.createTextNode(vm.additionalPropsNote))
    r.appendChild(root, note)

  if vm.unionTabs.len > 0:
    r.appendChild(root, renderUnionBar[R, E](r, vm.rootPath, vm.unionKind,
      vm.discriminatorProp, vm.unionTabs))

  if vm.rows.len > 0:
    let rowsEl = r.createElement("div")
    r.setAttribute(rowsEl, "class", schemaRowsClass)
    for row in vm.rows:
      r.appendChild(rowsEl, renderSchemaRow[R, E](r, row))
    r.appendChild(root, rowsEl)

  root

# --- SSR string mode (byte-for-byte identical) ----------------------------

proc badgeHtml(cls, label: string): string =
  "<span class=\"docs-badge " & cls & "\">" & escapeHtml(label) & "</span>"

proc unionBarHtml(path, unionKind, discProp: string;
                  tabs: seq[SchemaTreeUnionTab]): string =
  result = "<div class=\"" & schemaUnionBarClass & "\">"
  result.add "<span class=\"" & schemaUnionKindClass & "\">" & escapeHtml(unionKind) & "</span>"
  if discProp.len > 0:
    result.add "<span class=\"" & schemaDiscClass & "\">discriminator: " &
      escapeHtml(discProp) & "</span>"
  result.add "<div class=\"" & schemaUnionTabsClass & "\" role=\"tablist\" data-schema-union-path=\"" &
    escapeAttr(path) & "\">"
  for t in tabs:
    result.add "<button type=\"button\" class=\"" & schemaUnionTabClass &
      "\" role=\"tab\" aria-selected=\"" & (if t.selected: "true" else: "false") &
      "\" tabindex=\"" & (if t.selected: "0" else: "-1") &
      "\" data-schema-union-path=\"" & escapeAttr(path) &
      "\" data-schema-branch=\"" & $t.index & "\">" &
      escapeHtml(t.label) & "</button>"
  result.add "</div></div>"

proc schemaRowHtml(row: SchemaTreeRow): string =
  result = "<div class=\"" & schemaRowClass & "\" data-schema-path=\"" &
    escapeAttr(row.path) & "\" data-schema-depth=\"" & $row.depth & "\">"
  result.add "<div class=\"" & schemaRowHeadClass & "\">"
  result.add "<code class=\"" & schemaRowNameClass & "\">" & escapeHtml(row.name) & "</code>"
  result.add "<span class=\"" & schemaRowTypeClass & "\">" & escapeHtml(row.typeLabel) & "</span>"
  if row.required:
    result.add badgeHtml("docs-badge-required", "REQUIRED")
  else:
    result.add badgeHtml("docs-badge-optional", "OPTIONAL")
  if row.deprecated:
    result.add badgeHtml("docs-badge-deprecated", "DEPRECATED")
  if row.readOnly:
    result.add badgeHtml("docs-badge-optional", "READ-ONLY")
  if row.writeOnly:
    result.add badgeHtml("docs-badge-optional", "WRITE-ONLY")
  if row.cycleTargetHref.len > 0:
    let safe = safeDocUrl(row.cycleTargetHref)
    if safe.len > 0:
      result.add "<a class=\"" & schemaCycleLinkClass & "\" href=\"" &
        escapeAttr(safe) & "\">↺ definition</a>"
  result.add "</div>"

  if row.description.len > 0:
    result.add "<p class=\"" & schemaRowDescClass & "\">" & inlineCodeHtml(row.description) & "</p>"

  if row.constraintChips.len > 0 or row.defaultJson.len > 0 or row.exampleJson.len > 0:
    result.add "<div class=\"" & schemaConstraintsClass & "\">"
    if row.defaultJson.len > 0:
      result.add "<span class=\"" & schemaConstraintChipClass & "\">default: " &
        escapeHtml(row.defaultJson) & "</span>"
    if row.exampleJson.len > 0:
      result.add "<span class=\"" & schemaConstraintChipClass & "\">example: " &
        escapeHtml(row.exampleJson) & "</span>"
    for c in row.constraintChips:
      result.add "<span class=\"" & schemaConstraintChipClass & "\">" & escapeHtml(c) & "</span>"
    result.add "</div>"

  if row.unionTabs.len > 0:
    result.add unionBarHtml(row.path, row.unionKind, row.discriminatorProp, row.unionTabs)

  if row.expandable and row.children.len > 0:
    let openAttr = if row.expanded: " open=\"open\"" else: ""
    result.add "<details class=\"" & schemaDetailsClass & "\"" & openAttr & ">"
    result.add "<summary class=\"" & schemaSummaryClass & "\">Show properties (" &
      $row.children.len & ")</summary>"
    result.add "<div class=\"" & schemaRowsClass & "\">"
    for child in row.children:
      result.add schemaRowHtml(child)
    result.add "</div></details>"

  result.add "</div>"

proc renderSchemaTreeHtml*(vm: SchemaTreeViewModel): string =
  result = "<div class=\"" & schemaTreeClass & "\" data-schema-root=\"" &
    escapeAttr(vm.rootPath) & "\">"
  result.add "<div class=\"" & schemaTreeHeaderClass & "\">" &
    "<span class=\"" & schemaTreeTitleClass & "\">" & escapeHtml(vm.title) & "</span>" &
    "<span class=\"" & schemaTreeTypeClass & "\">" & escapeHtml(vm.typeLabel) & "</span></div>"
  if vm.description.len > 0:
    result.add "<p class=\"" & schemaTreeDescClass & "\">" & escapeHtml(vm.description) & "</p>"
  if vm.additionalPropsNote.len > 0:
    result.add "<p class=\"" & schemaTreeNoteClass & "\">" & escapeHtml(vm.additionalPropsNote) & "</p>"
  if vm.unionTabs.len > 0:
    result.add unionBarHtml(vm.rootPath, vm.unionKind, vm.discriminatorProp, vm.unionTabs)
  if vm.rows.len > 0:
    result.add "<div class=\"" & schemaRowsClass & "\">"
    for row in vm.rows:
      result.add schemaRowHtml(row)
    result.add "</div>"
  result.add "</div>"
