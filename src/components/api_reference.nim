## isonim-docs Layer 2 — rendering for the API reference ViewModels
## (`ApiReferenceViewModel` for M7 backward compatibility + reactive
## `ApiReferenceVM` for SOTA OpenAPI 3.0/3.1/3.2 three-column reference).
##
## Both tree (`renderApiReference*[R, E]`) and SSR string
## (`renderApiReferenceHtml*`) paths stay byte-for-byte identical.

import std/strutils
import isonim/ssr/escape
import ../core/openapi
import ../core/api_reference_vm
import ./schema_tree

const
  apiLayoutClass* = "docs-api-layout"
  apiRichLayoutClass* = "docs-ref-layout docs-api-layout"
  apiNavClass* = "docs-api-nav"
  apiNavListClass* = "docs-api-nav-list"
  apiNavLinkClass* = "docs-api-nav-link"
  apiContentClass* = "docs-api-content"
  apiSamplesClass* = "docs-api-samples"
  apiOperationClass* = "docs-api-operation"
  apiOperationTitleClass* = "docs-api-operation-title"
  apiMethodClass* = "docs-api-method"
  apiPathClass* = "docs-api-operation-path"
  apiSummaryClass* = "docs-api-summary"
  apiDescriptionClass* = "docs-api-description"
  apiParamTableClass* = "docs-api-param-table"
  apiResponseTableClass* = "docs-api-response-table"
  apiSchemaDetailsClass* = "docs-api-schema-details"
  apiSchemaSummaryClass* = "docs-api-schema-summary"
  apiSchemaTableClass* = "docs-api-schema-table"
  apiSchemaNestedClass* = "docs-api-schema-nested"
  apiSampleGroupClass* = "docs-api-sample-group"
  apiSampleClass* = "docs-api-sample"
  apiSampleLabelClass* = "docs-api-sample-label"
  apiSampleCodeClass* = "docs-api-sample-code"
  apiErrorClass* = "docs-api-errors"
  apiAnchorAttr* = "data-api-anchor"
  apiTargetAttr* = "data-api-target"
  apiSchemaMaxDepth = 6

proc yesNo(b: bool): string = (if b: "yes" else: "no")

proc statusBadgeClass(status: string): string =
  if status.startsWith("2"): "docs-badge-get docs-tabular"
  elif status.startsWith("3"): "docs-badge-post docs-tabular"
  elif status.startsWith("4"): "docs-badge-deprecated docs-tabular"
  elif status.startsWith("5"): "docs-badge-delete docs-tabular"
  else: "docs-badge-optional docs-tabular"

# ==========================================================================
# M7 Legacy Snapshot Renderer (100% preserved for existing tests/callers)
# ==========================================================================

proc addCell[R, E](r: R; row: E; tag, text: string) =
  let cell = r.createElement(tag)
  r.appendChild(cell, r.createTextNode(text))
  r.appendChild(row, cell)

proc renderApiSchema[R, E](r: R; schema: OpenApiSchema; depth: int): E =
  let details = r.createElement("details")
  r.setAttribute(details, "class", apiSchemaDetailsClass)
  if depth == 0: r.setAttribute(details, "open", "open")

  let summary = r.createElement("summary")
  r.setAttribute(summary, "class", apiSchemaSummaryClass)
  let label = if schema != nil and schemaTypeLabel(schema).len > 0: schemaTypeLabel(schema) else: "schema"
  r.appendChild(summary, r.createTextNode(label))
  r.appendChild(details, summary)

  if schema != nil and schema.properties.len > 0 and depth < apiSchemaMaxDepth:
    let table = r.createElement("table")
    r.setAttribute(table, "class", apiSchemaTableClass)
    let thead = r.createElement("thead")
    let headRow = r.createElement("tr")
    for h in ["Field", "Type", "Required", "Description"]:
      addCell[R, E](r, headRow, "th", h)
    r.appendChild(thead, headRow)
    r.appendChild(table, thead)
    let tbody = r.createElement("tbody")
    for prop in schema.properties:
      let required = prop.name in schema.required
      let row = r.createElement("tr")
      addCell[R, E](r, row, "td", prop.name)
      addCell[R, E](r, row, "td", schemaTypeLabel(prop.schema))
      addCell[R, E](r, row, "td", yesNo(required))
      addCell[R, E](r, row, "td", (if prop.schema != nil: prop.schema.description else: ""))
      r.appendChild(tbody, row)
      let child = prop.schema
      let nests = child != nil and (child.properties.len > 0 or
        (child.typ == "array" and child.items != nil and child.items.properties.len > 0))
      if nests and depth + 1 < apiSchemaMaxDepth:
        let nestedRow = r.createElement("tr")
        r.setAttribute(nestedRow, "class", apiSchemaNestedClass)
        let cell = r.createElement("td")
        r.setAttribute(cell, "colspan", "4")
        let nestedSchema = if child.typ == "array" and child.items != nil: child.items else: child
        r.appendChild(cell, renderApiSchema[R, E](r, nestedSchema, depth + 1))
        r.appendChild(nestedRow, cell)
        r.appendChild(tbody, nestedRow)
    r.appendChild(table, tbody)
    r.appendChild(details, table)
  details

proc renderMethodBadge[R, E](r: R; methodUpper, methodClass: string): E =
  let span = r.createElement("span")
  r.setAttribute(span, "class", apiMethodClass & " " & methodClass)
  r.appendChild(span, r.createTextNode(methodUpper))
  span

proc renderApiNav[R, E](r: R; vm: ApiReferenceViewModel): E =
  let navEl = r.createElement("nav")
  r.setAttribute(navEl, "class", apiNavClass)
  r.setAttribute(navEl, "aria-label", "API endpoints")
  let list = r.createElement("ul")
  r.setAttribute(list, "class", apiNavListClass)
  for e in vm.navEntries:
    let li = r.createElement("li")
    let a = r.createElement("a")
    r.setAttribute(a, "class", apiNavLinkClass)
    r.setAttribute(a, "href", "#" & e.anchorId)
    r.setAttribute(a, apiTargetAttr, e.anchorId)
    r.appendChild(a, renderMethodBadge[R, E](r, e.methodUpper, e.methodClass))
    let pathSpan = r.createElement("span")
    r.setAttribute(pathSpan, "class", apiPathClass)
    r.appendChild(pathSpan, r.createTextNode(e.path))
    r.appendChild(a, pathSpan)
    r.appendChild(li, a)
    r.appendChild(list, li)
  r.appendChild(navEl, list)
  navEl

proc renderParamTable[R, E](r: R; rows: seq[ApiParamRow]): E =
  let table = r.createElement("table")
  r.setAttribute(table, "class", apiParamTableClass)
  let thead = r.createElement("thead")
  let headRow = r.createElement("tr")
  for h in ["Name", "In", "Type", "Required", "Description"]:
    addCell[R, E](r, headRow, "th", h)
  r.appendChild(thead, headRow)
  r.appendChild(table, thead)
  let tbody = r.createElement("tbody")
  for row in rows:
    let tr = r.createElement("tr")
    addCell[R, E](r, tr, "td", row.name)
    addCell[R, E](r, tr, "td", row.location)
    addCell[R, E](r, tr, "td", row.typ)
    addCell[R, E](r, tr, "td", yesNo(row.required))
    addCell[R, E](r, tr, "td", row.description)
    r.appendChild(tbody, tr)
  r.appendChild(table, tbody)
  table

proc renderResponseTable[R, E](r: R; rows: seq[ApiResponseRow]): E =
  let table = r.createElement("table")
  r.setAttribute(table, "class", apiResponseTableClass)
  let thead = r.createElement("thead")
  let headRow = r.createElement("tr")
  for h in ["Status", "Description", "Type"]:
    addCell[R, E](r, headRow, "th", h)
  r.appendChild(thead, headRow)
  r.appendChild(table, thead)
  let tbody = r.createElement("tbody")
  for row in rows:
    let tr = r.createElement("tr")
    addCell[R, E](r, tr, "td", row.status)
    addCell[R, E](r, tr, "td", row.description)
    addCell[R, E](r, tr, "td", row.typ)
    r.appendChild(tbody, tr)
  r.appendChild(table, tbody)
  table

proc renderOperation[R, E](r: R; ep: ApiEndpointViewModel): E =
  let section = r.createElement("section")
  r.setAttribute(section, "class", apiOperationClass)
  r.setAttribute(section, "id", ep.anchorId)
  r.setAttribute(section, apiAnchorAttr, ep.anchorId)

  let h2 = r.createElement("h2")
  r.setAttribute(h2, "class", apiOperationTitleClass)
  r.appendChild(h2, renderMethodBadge[R, E](r, ep.methodUpper, ep.methodClass))
  let pathSpan = r.createElement("span")
  r.setAttribute(pathSpan, "class", apiPathClass)
  r.appendChild(pathSpan, r.createTextNode(ep.path))
  r.appendChild(h2, pathSpan)
  r.appendChild(section, h2)

  if ep.summary.len > 0:
    let p = r.createElement("p")
    r.setAttribute(p, "class", apiSummaryClass)
    r.appendChild(p, r.createTextNode(ep.summary))
    r.appendChild(section, p)
  if ep.description.len > 0:
    let p = r.createElement("p")
    r.setAttribute(p, "class", apiDescriptionClass)
    appendInlineCode[R, E](r, p, ep.description)
    r.appendChild(section, p)

  if ep.parameters.len > 0:
    r.appendChild(section, renderParamTable[R, E](r, ep.parameters))
  if ep.requestBody.present:
    r.appendChild(section, renderApiSchema[R, E](r, ep.requestBody.schema, 0))
  if ep.responses.len > 0:
    r.appendChild(section, renderResponseTable[R, E](r, ep.responses))
    for resp in ep.responses:
      if resp.schema != nil and resp.schema.properties.len > 0:
        r.appendChild(section, renderApiSchema[R, E](r, resp.schema, 0))
  section

proc renderSampleGroup[R, E](r: R; ep: ApiEndpointViewModel): E =
  let group = r.createElement("div")
  r.setAttribute(group, "class", apiSampleGroupClass)
  r.setAttribute(group, apiAnchorAttr, ep.anchorId)
  for sample in ep.samples:
    let box = r.createElement("div")
    r.setAttribute(box, "class", apiSampleClass)
    let label = r.createElement("div")
    r.setAttribute(label, "class", apiSampleLabelClass)
    r.appendChild(label, r.createTextNode(sample.label))
    r.appendChild(box, label)
    let pre = r.createElement("pre")
    r.setAttribute(pre, "class", apiSampleCodeClass)
    let code = r.createElement("code")
    r.setAttribute(code, "class", "language-" & sample.lang)
    r.appendChild(code, r.createTextNode(sample.code))
    r.appendChild(pre, code)
    r.appendChild(box, pre)
    r.appendChild(group, box)
  group

proc renderApiReference*[R, E](r: R; vm: ApiReferenceViewModel): E =
  let layout = r.createElement("div")
  r.setAttribute(layout, "class", apiLayoutClass)
  if vm.errors.len > 0:
    let errBox = r.createElement("div")
    r.setAttribute(errBox, "class", apiErrorClass)
    r.appendChild(errBox, r.createTextNode("This API spec could not be fully parsed: " &
      vm.errors.join("; ")))
    r.appendChild(layout, errBox)
  r.appendChild(layout, renderApiNav[R, E](r, vm))
  let content = r.createElement("div")
  r.setAttribute(content, "class", apiContentClass)
  for ep in vm.endpoints:
    r.appendChild(content, renderOperation[R, E](r, ep))
  r.appendChild(layout, content)
  let samples = r.createElement("div")
  r.setAttribute(samples, "class", apiSamplesClass)
  for ep in vm.endpoints:
    r.appendChild(samples, renderSampleGroup[R, E](r, ep))
  r.appendChild(layout, samples)
  layout

proc methodBadgeHtml(methodUpper, methodClass: string): string =
  "<span class=\"" & apiMethodClass & " " & methodClass & "\">" & escapeHtml(methodUpper) & "</span>"

proc apiSchemaHtml(schema: OpenApiSchema; depth: int): string =
  let openAttr = if depth == 0: " open" else: ""
  result = "<details class=\"" & apiSchemaDetailsClass & "\"" & openAttr & ">"
  let label = if schema != nil and schemaTypeLabel(schema).len > 0: schemaTypeLabel(schema) else: "schema"
  result.add "<summary class=\"" & apiSchemaSummaryClass & "\">" & escapeHtml(label) & "</summary>"
  if schema != nil and schema.properties.len > 0 and depth < apiSchemaMaxDepth:
    result.add "<table class=\"" & apiSchemaTableClass & "\"><thead><tr>"
    for h in ["Field", "Type", "Required", "Description"]:
      result.add "<th>" & h & "</th>"
    result.add "</tr></thead><tbody>"
    for prop in schema.properties:
      let required = prop.name in schema.required
      result.add "<tr><td>" & escapeHtml(prop.name) & "</td><td>" &
        escapeHtml(schemaTypeLabel(prop.schema)) & "</td><td>" & yesNo(required) &
        "</td><td>" & escapeHtml(if prop.schema != nil: prop.schema.description else: "") &
        "</td></tr>"
      let child = prop.schema
      let nests = child != nil and (child.properties.len > 0 or
        (child.typ == "array" and child.items != nil and child.items.properties.len > 0))
      if nests and depth + 1 < apiSchemaMaxDepth:
        let nestedSchema = if child.typ == "array" and child.items != nil: child.items else: child
        result.add "<tr class=\"" & apiSchemaNestedClass & "\"><td colspan=\"4\">" &
          apiSchemaHtml(nestedSchema, depth + 1) & "</td></tr>"
    result.add "</tbody></table>"
  result.add "</details>"

proc apiNavHtml(vm: ApiReferenceViewModel): string =
  result = "<nav class=\"" & apiNavClass & "\" aria-label=\"API endpoints\"><ul class=\"" &
    apiNavListClass & "\">"
  for e in vm.navEntries:
    result.add "<li><a class=\"" & apiNavLinkClass & "\" href=\"#" & escapeAttr(e.anchorId) &
      "\" " & apiTargetAttr & "=\"" & escapeAttr(e.anchorId) & "\">" &
      methodBadgeHtml(e.methodUpper, e.methodClass) &
      "<span class=\"" & apiPathClass & "\">" & escapeHtml(e.path) & "</span></a></li>"
  result.add "</ul></nav>"

proc paramTableHtml(rows: seq[ApiParamRow]): string =
  result = "<table class=\"" & apiParamTableClass & "\"><thead><tr>"
  for h in ["Name", "In", "Type", "Required", "Description"]:
    result.add "<th>" & h & "</th>"
  result.add "</tr></thead><tbody>"
  for row in rows:
    result.add "<tr><td>" & escapeHtml(row.name) & "</td><td>" & escapeHtml(row.location) &
      "</td><td>" & escapeHtml(row.typ) & "</td><td>" & yesNo(row.required) &
      "</td><td>" & escapeHtml(row.description) & "</td></tr>"
  result.add "</tbody></table>"

proc responseTableHtml(rows: seq[ApiResponseRow]): string =
  result = "<table class=\"" & apiResponseTableClass & "\"><thead><tr>"
  for h in ["Status", "Description", "Type"]:
    result.add "<th>" & h & "</th>"
  result.add "</tr></thead><tbody>"
  for row in rows:
    result.add "<tr><td>" & escapeHtml(row.status) & "</td><td>" & escapeHtml(row.description) &
      "</td><td>" & escapeHtml(row.typ) & "</td></tr>"
  result.add "</tbody></table>"

proc operationHtml(ep: ApiEndpointViewModel): string =
  result = "<section class=\"" & apiOperationClass & "\" id=\"" & escapeAttr(ep.anchorId) &
    "\" " & apiAnchorAttr & "=\"" & escapeAttr(ep.anchorId) & "\">"
  result.add "<h2 class=\"" & apiOperationTitleClass & "\">" &
    methodBadgeHtml(ep.methodUpper, ep.methodClass) &
    "<span class=\"" & apiPathClass & "\">" & escapeHtml(ep.path) & "</span></h2>"
  if ep.summary.len > 0:
    result.add "<p class=\"" & apiSummaryClass & "\">" & escapeHtml(ep.summary) & "</p>"
  if ep.description.len > 0:
    result.add "<p class=\"" & apiDescriptionClass & "\">" & inlineCodeHtml(ep.description) & "</p>"
  if ep.parameters.len > 0:
    result.add paramTableHtml(ep.parameters)
  if ep.requestBody.present:
    result.add apiSchemaHtml(ep.requestBody.schema, 0)
  if ep.responses.len > 0:
    result.add responseTableHtml(ep.responses)
    for resp in ep.responses:
      if resp.schema != nil and resp.schema.properties.len > 0:
        result.add apiSchemaHtml(resp.schema, 0)
  result.add "</section>"

proc sampleGroupHtml(ep: ApiEndpointViewModel): string =
  result = "<div class=\"" & apiSampleGroupClass & "\" " & apiAnchorAttr & "=\"" &
    escapeAttr(ep.anchorId) & "\">"
  for sample in ep.samples:
    result.add "<div class=\"" & apiSampleClass & "\"><div class=\"" & apiSampleLabelClass &
      "\">" & escapeHtml(sample.label) & "</div><pre class=\"" & apiSampleCodeClass &
      "\"><code class=\"language-" & escapeAttr(sample.lang) & "\">" & escapeHtml(sample.code) &
      "</code></pre></div>"
  result.add "</div>"

proc renderApiReferenceHtml*(vm: ApiReferenceViewModel): string =
  result = "<div class=\"" & apiLayoutClass & "\">"
  if vm.errors.len > 0:
    result.add "<div class=\"" & apiErrorClass & "\">This API spec could not be fully parsed: " &
      escapeHtml(vm.errors.join("; ")) & "</div>"
  result.add apiNavHtml(vm)
  result.add "<div class=\"" & apiContentClass & "\">"
  for ep in vm.endpoints:
    result.add operationHtml(ep)
  result.add "</div>"
  result.add "<div class=\"" & apiSamplesClass & "\">"
  for ep in vm.endpoints:
    result.add sampleGroupHtml(ep)
  result.add "</div>"
  result.add "</div>"

# ==========================================================================
# SOTA OpenAPI 3.0 / 3.1 / 3.2 Reactive ViewModel Renderer (`ApiReferenceVM`)
# ==========================================================================

proc makeBadge[R, E](r: R; cls, label: string): E =
  let span = r.createElement("span")
  r.setAttribute(span, "class", "docs-badge " & cls)
  r.appendChild(span, r.createTextNode(label))
  span

proc badgeHtml(cls, label: string): string =
  "<span class=\"docs-badge " & cls & "\">" & escapeHtml(label) & "</span>"

proc appendPathSegments[R, E](r: R; parent: E; path: string) =
  ## Emits each `/segment` in an inline-block span so long REST paths break
  ## cleanly at `/` separators instead of splitting `{commit_sha}` mid-word.
  if not path.contains('/'):
    r.appendChild(parent, r.createTextNode(path))
    return
  var i = 0
  let n = path.len
  while i < n:
    var j = i + 1
    while j < n and path[j] != '/':
      inc j
    let seg = r.createElement("span")
    r.setAttribute(seg, "class", "docs-api-path-seg")
    r.appendChild(seg, r.createTextNode(path[i ..< j]))
    r.appendChild(parent, seg)
    i = j

proc pathSegmentsHtml(path: string): string =
  if not path.contains('/'):
    return escapeHtml(path)
  var i = 0
  let n = path.len
  while i < n:
    var j = i + 1
    while j < n and path[j] != '/':
      inc j
    result.add "<span class=\"docs-api-path-seg\">" & escapeHtml(path[i ..< j]) & "</span>"
    i = j

proc renderRichApiNav[R, E](r: R; vm: ApiReferenceVM; groups: seq[ApiTagGroup];
                            sidebarExtras: proc(nav: E) = nil): E =
  let nav = r.createElement("nav")
  r.setAttribute(nav, "class", "docs-ref-nav " & apiNavClass)
  r.setAttribute(nav, "aria-label", "API endpoints")

  let hdr = r.createElement("div")
  r.setAttribute(hdr, "class", "docs-ref-nav-header")
  let t = r.createElement("span")
  r.setAttribute(t, "class", "docs-ref-nav-title")
  r.appendChild(t, r.createTextNode(vm.title()))
  r.appendChild(hdr, t)
  if vm.spec.version.len > 0:
    r.appendChild(hdr, makeBadge[R, E](r, "docs-badge-optional docs-tabular", "v" & vm.spec.version))
  r.appendChild(nav, hdr)

  let search = r.createElement("input")
  r.setAttribute(search, "type", "search")
  r.setAttribute(search, "class", "docs-ref-search docs-api-search")
  r.setAttribute(search, "placeholder", "Filter endpoints, paths… (/)")
  r.setAttribute(search, "aria-label", "Filter REST API endpoints")
  r.setAttribute(search, "value", vm.endpointQuery.val)
  r.appendChild(nav, search)

  for grp in groups:
    let sec = r.createElement("div")
    r.setAttribute(sec, "class", "docs-api-tag-group")
    let tBtn = r.createElement("button")
    r.setAttribute(tBtn, "type", "button")
    r.setAttribute(tBtn, "class", "docs-api-tag-heading")
    r.setAttribute(tBtn, "data-api-tag", grp.name)
    r.setAttribute(tBtn, "aria-pressed", (if grp.isActive: "true" else: "false"))
    r.appendChild(tBtn, r.createTextNode(grp.name))
    r.appendChild(sec, tBtn)

    let ul = r.createElement("ul")
    r.setAttribute(ul, "class", apiNavListClass)
    for e in grp.entries:
      let li = r.createElement("li")
      let a = r.createElement("a")
      r.setAttribute(a, "class", apiNavLinkClass & (if e.deprecated: " docs-api-deprecated" else: ""))
      r.setAttribute(a, "href", "#" & e.anchorId)
      r.setAttribute(a, apiTargetAttr, e.anchorId)
      if e.anchorId == vm.activeOperationAnchor.val:
        r.setAttribute(a, "aria-current", "location")
      r.appendChild(a, renderMethodBadge[R, E](r, e.methodUpper, e.methodClass))
      let pSpan = r.createElement("span")
      r.setAttribute(pSpan, "class", apiPathClass & " docs-no-ligatures")
      r.setAttribute(pSpan, "title", e.path)
      appendPathSegments[R, E](r, pSpan, e.path)
      r.appendChild(a, pSpan)
      r.appendChild(li, a)
      r.appendChild(ul, li)
    r.appendChild(sec, ul)
    r.appendChild(nav, sec)
  if sidebarExtras != nil:
    sidebarExtras(nav)
  nav

proc renderRichEndpoint[R, E](r: R; ep: ApiRichEndpointView): E =
  let sec = r.createElement("section")
  r.setAttribute(sec, "class", apiOperationClass)
  r.setAttribute(sec, "id", ep.anchorId)
  r.setAttribute(sec, apiAnchorAttr, ep.anchorId)

  let h2 = r.createElement("h2")
  r.setAttribute(h2, "class", apiOperationTitleClass)
  r.appendChild(h2, renderMethodBadge[R, E](r, ep.methodUpper, ep.methodClass))
  let pSpan = r.createElement("span")
  r.setAttribute(pSpan, "class", apiPathClass & " docs-no-ligatures")
  r.appendChild(pSpan, r.createTextNode(ep.path))
  r.appendChild(h2, pSpan)
  if ep.deprecated:
    r.appendChild(h2, makeBadge[R, E](r, "docs-badge-deprecated", "DEPRECATED"))
  if ep.hasSse:
    r.appendChild(h2, makeBadge[R, E](r, "docs-badge-mcp-tool", "SSE STREAM"))
  r.appendChild(sec, h2)

  if ep.summary.len > 0:
    let p = r.createElement("p")
    r.setAttribute(p, "class", apiSummaryClass)
    r.appendChild(p, r.createTextNode(ep.summary))
    r.appendChild(sec, p)
  if ep.description.len > 0:
    let p = r.createElement("p")
    r.setAttribute(p, "class", apiDescriptionClass)
    appendInlineCode[R, E](r, p, ep.description)
    r.appendChild(sec, p)

  # Auth Card
  let authCard = r.createElement("div")
  r.setAttribute(authCard, "class", "docs-api-auth-card")
  let authLbl = r.createElement("span")
  r.setAttribute(authLbl, "class", "docs-api-auth-label")
  r.appendChild(authLbl, r.createTextNode("Authentication"))
  r.appendChild(authCard, authLbl)
  if ep.isPublic:
    r.appendChild(authCard, makeBadge[R, E](r, "docs-badge-optional", "PUBLIC (NO AUTH)"))
  else:
    for b in ep.authBadges:
      r.appendChild(authCard, makeBadge[R, E](r, "docs-badge-dir-c2s", b.label))
  if ep.rateLimitNotes.len > 0:
    r.appendChild(authCard, makeBadge[R, E](r, "docs-badge-optional", ep.rateLimitNotes))
  r.appendChild(sec, authCard)

  if ep.parameters.len > 0:
    let h3 = r.createElement("h3")
    r.setAttribute(h3, "class", "docs-ref-subheading")
    r.appendChild(h3, r.createTextNode("Parameters"))
    r.appendChild(sec, h3)
    let scroller = r.createElement("div")
    r.setAttribute(scroller, "class", "docs-ref-table-wrap")
    r.appendChild(scroller, renderParamTable[R, E](r, ep.parameters))
    r.appendChild(sec, scroller)

  if ep.hasRequestBody:
    let h3 = r.createElement("h3")
    r.setAttribute(h3, "class", "docs-ref-subheading")
    r.appendChild(h3, r.createTextNode("Request Body (" & ep.activeMediaType & ")"))
    r.appendChild(sec, h3)
    r.appendChild(sec, renderSchemaTree[R, E](r, ep.requestTree))

  if ep.responses.len > 0:
    let h3 = r.createElement("h3")
    r.setAttribute(h3, "class", "docs-ref-subheading")
    r.appendChild(h3, r.createTextNode("Responses"))
    r.appendChild(sec, h3)
    for resp in ep.responses:
      if not resp.isError and resp.hasSchema:
        let box = r.createElement("div")
        r.setAttribute(box, "class", "docs-api-resp-block")
        let rh = r.createElement("div")
        r.setAttribute(rh, "class", "docs-api-resp-head")
        r.appendChild(rh, makeBadge[R, E](r, statusBadgeClass(resp.status), resp.status))
        let desc = r.createElement("span")
        appendInlineCode[R, E](r, desc, resp.description)
        r.appendChild(rh, desc)
        r.appendChild(box, rh)
        r.appendChild(box, renderSchemaTree[R, E](r, resp.schemaTree))
        r.appendChild(sec, box)

  if ep.errorResponses.len > 0:
    let h3 = r.createElement("h3")
    r.setAttribute(h3, "class", "docs-ref-subheading")
    r.appendChild(h3, r.createTextNode("Error Matrix"))
    r.appendChild(sec, h3)
    let scroller = r.createElement("div")
    r.setAttribute(scroller, "class", "docs-ref-table-wrap")
    let tbl = r.createElement("table")
    r.setAttribute(tbl, "class", "docs-ref-table docs-api-error-table")
    let thead = r.createElement("thead")
    let htr = r.createElement("tr")
    for h in ["Status", "Description", "Headers"]:
      addCell[R, E](r, htr, "th", h)
    r.appendChild(thead, htr)
    r.appendChild(tbl, thead)
    let tbody = r.createElement("tbody")
    for err in ep.errorResponses:
      let tr = r.createElement("tr")
      let sTd = r.createElement("td")
      r.appendChild(sTd, makeBadge[R, E](r, statusBadgeClass(err.status), err.status))
      r.appendChild(tr, sTd)
      addCell[R, E](r, tr, "td", err.description)
      var hdrNames: seq[string] = @[]
      for h in err.headers: hdrNames.add h.name
      addCell[R, E](r, tr, "td", if hdrNames.len > 0: hdrNames.join(", ") else: "—")
      r.appendChild(tbody, tr)
    r.appendChild(tbl, tbody)
    r.appendChild(scroller, tbl)
    r.appendChild(sec, scroller)

  sec

proc renderRichApiRail[R, E](r: R; vm: ApiReferenceVM; eps: seq[ApiRichEndpointView]): E =
  let rail = r.createElement("aside")
  r.setAttribute(rail, "class", "docs-ref-rail " & apiSamplesClass)
  r.setAttribute(rail, "aria-label", "Code Examples and Responses")
  let curLang = vm.selectedSampleLang.val

  for ep in eps:
    let grp = r.createElement("div")
    r.setAttribute(grp, "class", apiSampleGroupClass)
    r.setAttribute(grp, apiAnchorAttr, ep.anchorId)

    # Request snippet card
    let reqCard = r.createElement("div")
    r.setAttribute(reqCard, "class", "docs-ref-code-card")
    let head = r.createElement("div")
    r.setAttribute(head, "class", "docs-ref-code-card-head")
    let lbl = r.createElement("span")
    r.setAttribute(lbl, "class", "docs-ref-code-card-label docs-no-ligatures")
    r.appendChild(lbl, r.createTextNode(ep.methodUpper & " " & ep.path))
    r.appendChild(head, lbl)
    let copyBtn = r.createElement("button")
    r.setAttribute(copyBtn, "type", "button")
    r.setAttribute(copyBtn, "class", "docs-ref-btn-copy")
    r.setAttribute(copyBtn, "data-api-copy", ep.anchorId)
    r.appendChild(copyBtn, r.createTextNode("Copy"))
    r.appendChild(head, copyBtn)
    r.appendChild(reqCard, head)

    let lTabs = r.createElement("div")
    r.setAttribute(lTabs, "class", "docs-ref-segmented docs-api-lang-tabs")
    r.setAttribute(lTabs, "role", "tablist")
    for l in ApiSampleLang:
      let b = r.createElement("button")
      r.setAttribute(b, "type", "button")
      r.setAttribute(b, "class", "docs-ref-seg-btn")
      r.setAttribute(b, "role", "tab")
      r.setAttribute(b, "aria-selected", (if l == curLang: "true" else: "false"))
      r.setAttribute(b, "data-api-lang", langToString(l))
      r.appendChild(b, r.createTextNode(langLabel(l)))
      r.appendChild(lTabs, b)
    r.appendChild(reqCard, lTabs)

    var chosenSample = if ep.samples.len > 0: ep.samples[0] else: ApiCodeSample()
    for s in ep.samples:
      if s.label == langLabel(curLang):
        chosenSample = s
        break
    let pre = r.createElement("pre")
    r.setAttribute(pre, "class", "docs-ref-code-pre")
    let code = r.createElement("code")
    r.setAttribute(code, "class", "language-" & chosenSample.lang)
    r.appendChild(code, r.createTextNode(chosenSample.code))
    r.appendChild(pre, code)
    r.appendChild(reqCard, pre)
    r.appendChild(grp, reqCard)

    # Response status / SSE card
    if ep.responses.len > 0:
      let respCard = r.createElement("div")
      r.setAttribute(respCard, "class", "docs-ref-code-card docs-api-response-card")
      let rHead = r.createElement("div")
      r.setAttribute(rHead, "class", "docs-ref-code-card-head")
      let rLbl = r.createElement("span")
      r.setAttribute(rLbl, "class", "docs-ref-code-card-label")
      r.appendChild(rLbl, r.createTextNode("Response"))
      r.appendChild(rHead, rLbl)
      let rCopy = r.createElement("button")
      r.setAttribute(rCopy, "type", "button")
      r.setAttribute(rCopy, "class", "docs-ref-btn-copy")
      r.setAttribute(rCopy, "data-api-resp-copy", ep.anchorId)
      r.appendChild(rCopy, r.createTextNode("Copy"))
      r.appendChild(rHead, rCopy)
      r.appendChild(respCard, rHead)
      let rTabs = r.createElement("div")
      r.setAttribute(rTabs, "class", "docs-ref-segmented docs-api-status-tabs")
      r.setAttribute(rTabs, "role", "tablist")
      var activeResp = ep.responses[0]
      for resp in ep.responses:
        let isAct = resp.status == ep.activeResponseStatus
        if isAct: activeResp = resp
        let b = r.createElement("button")
        r.setAttribute(b, "type", "button")
        r.setAttribute(b, "class", "docs-ref-seg-btn docs-tabular")
        r.setAttribute(b, "role", "tab")
        r.setAttribute(b, "aria-selected", (if isAct: "true" else: "false"))
        r.setAttribute(b, "data-api-op", ep.anchorId)
        r.setAttribute(b, "data-api-status", resp.status)
        r.appendChild(b, r.createTextNode(resp.status))
        r.appendChild(rTabs, b)
      r.appendChild(respCard, rTabs)

      if activeResp.isSse and activeResp.sseEvents.len > 0:
        let sseList = r.createElement("div")
        r.setAttribute(sseList, "class", "docs-api-sse-stream")
        for idx, ev in activeResp.sseEvents:
          if ep.ssePlaybackIndex >= 0 and idx > ep.ssePlaybackIndex: continue
          let frame = r.createElement("div")
          r.setAttribute(frame, "class", "docs-api-sse-frame")
          let fHead = r.createElement("div")
          r.setAttribute(fHead, "class", "docs-api-sse-frame-head")
          r.appendChild(fHead, makeBadge[R, E](r, "docs-badge-mcp-tool", "event: " & ev.eventName))
          if ev.summary.len > 0:
            let s = r.createElement("span")
            r.appendChild(s, r.createTextNode(ev.summary))
            r.appendChild(fHead, s)
          r.appendChild(frame, fHead)
          let fPre = r.createElement("pre")
          r.setAttribute(fPre, "class", "docs-ref-code-pre")
          let fCode = r.createElement("code")
          r.setAttribute(fCode, "class", "language-json")
          r.appendChild(fCode, r.createTextNode("data: " & ev.exampleJson))
          r.appendChild(fPre, fCode)
          r.appendChild(frame, fPre)
          r.appendChild(sseList, frame)
        r.appendChild(respCard, sseList)
      else:
        let rPre = r.createElement("pre")
        r.setAttribute(rPre, "class", "docs-ref-code-pre")
        let rCode = r.createElement("code")
        r.setAttribute(rCode, "class", "language-json")
        let bodyTxt = if activeResp.exampleJson.len > 0: activeResp.exampleJson else: "{}"
        r.appendChild(rCode, r.createTextNode(bodyTxt))
        r.appendChild(rPre, rCode)
        r.appendChild(respCard, rPre)
      r.appendChild(grp, respCard)

    r.appendChild(rail, grp)
  rail

proc renderApiReference*[R, E](r: R; vm: ApiReferenceVM;
                               sidebarExtras: proc(nav: E) = nil): E =
  let groups = vm.tagGroups.val
  let eps = vm.visibleEndpoints.val
  let layout = r.createElement("div")
  r.setAttribute(layout, "class", apiRichLayoutClass)
  r.setAttribute(layout, "data-ref-kind", "api")
  if vm.errors.len > 0:
    let errBox = r.createElement("div")
    r.setAttribute(errBox, "class", apiErrorClass)
    r.appendChild(errBox, r.createTextNode("This API spec could not be fully parsed: " &
      vm.errors.join("; ")))
    r.appendChild(layout, errBox)
  r.appendChild(layout, renderRichApiNav[R, E](r, vm, groups, sidebarExtras))
  let content = r.createElement("div")
  r.setAttribute(content, "class", "docs-ref-main " & apiContentClass)
  for ep in eps:
    r.appendChild(content, renderRichEndpoint[R, E](r, ep))
  r.appendChild(layout, content)
  r.appendChild(layout, renderRichApiRail[R, E](r, vm, eps))
  layout

# --- SSR string mode for `ApiReferenceVM` (byte-for-byte identical) -------

proc richApiNavHtml(vm: ApiReferenceVM; groups: seq[ApiTagGroup];
                    sidebarExtrasHtml = ""): string =
  result = "<nav class=\"docs-ref-nav " & apiNavClass & "\" aria-label=\"API endpoints\">" &
    "<div class=\"docs-ref-nav-header\"><span class=\"docs-ref-nav-title\">" &
    escapeHtml(vm.title()) & "</span>"
  if vm.spec.version.len > 0:
    result.add badgeHtml("docs-badge-optional docs-tabular", "v" & vm.spec.version)
  result.add "</div>" &
    "<input type=\"search\" class=\"docs-ref-search docs-api-search\" placeholder=\"Filter endpoints, paths… (/)\" aria-label=\"Filter REST API endpoints\" value=\"" &
    escapeAttr(vm.endpointQuery.val) & "\" />"
  for grp in groups:
    result.add "<div class=\"docs-api-tag-group\"><button type=\"button\" class=\"docs-api-tag-heading\" data-api-tag=\"" &
      escapeAttr(grp.name) & "\" aria-pressed=\"" & (if grp.isActive: "true" else: "false") & "\">" &
      escapeHtml(grp.name) & "</button><ul class=\"" & apiNavListClass & "\">"
    for e in grp.entries:
      let curAttr = if e.anchorId == vm.activeOperationAnchor.val: " aria-current=\"location\"" else: ""
      let depCls = if e.deprecated: " docs-api-deprecated" else: ""
      result.add "<li><a class=\"" & apiNavLinkClass & depCls & "\" href=\"#" &
        escapeAttr(e.anchorId) & "\" " & apiTargetAttr & "=\"" & escapeAttr(e.anchorId) & "\"" &
        curAttr & ">" & methodBadgeHtml(e.methodUpper, e.methodClass) &
        "<span class=\"" & apiPathClass & " docs-no-ligatures\" title=\"" &
        escapeAttr(e.path) & "\">" & pathSegmentsHtml(e.path) & "</span></a></li>"
    result.add "</ul></div>"
  result.add sidebarExtrasHtml & "</nav>"

proc richEndpointHtml(ep: ApiRichEndpointView): string =
  result = "<section class=\"" & apiOperationClass & "\" id=\"" & escapeAttr(ep.anchorId) &
    "\" " & apiAnchorAttr & "=\"" & escapeAttr(ep.anchorId) & "\">"
  result.add "<h2 class=\"" & apiOperationTitleClass & "\">" &
    methodBadgeHtml(ep.methodUpper, ep.methodClass) &
    "<span class=\"" & apiPathClass & " docs-no-ligatures\">" & escapeHtml(ep.path) & "</span>"
  if ep.deprecated: result.add badgeHtml("docs-badge-deprecated", "DEPRECATED")
  if ep.hasSse: result.add badgeHtml("docs-badge-mcp-tool", "SSE STREAM")
  result.add "</h2>"
  if ep.summary.len > 0:
    result.add "<p class=\"" & apiSummaryClass & "\">" & escapeHtml(ep.summary) & "</p>"
  if ep.description.len > 0:
    result.add "<p class=\"" & apiDescriptionClass & "\">" & inlineCodeHtml(ep.description) & "</p>"
  result.add "<div class=\"docs-api-auth-card\"><span class=\"docs-api-auth-label\">Authentication</span>"
  if ep.isPublic:
    result.add badgeHtml("docs-badge-optional", "PUBLIC (NO AUTH)")
  else:
    for b in ep.authBadges:
      result.add badgeHtml("docs-badge-dir-c2s", b.label)
  if ep.rateLimitNotes.len > 0:
    result.add badgeHtml("docs-badge-optional", ep.rateLimitNotes)
  result.add "</div>"
  if ep.parameters.len > 0:
    result.add "<h3 class=\"docs-ref-subheading\">Parameters</h3><div class=\"docs-ref-table-wrap\">" &
      paramTableHtml(ep.parameters) & "</div>"
  if ep.hasRequestBody:
    result.add "<h3 class=\"docs-ref-subheading\">Request Body (" & escapeHtml(ep.activeMediaType) &
      ")</h3>" & renderSchemaTreeHtml(ep.requestTree)
  if ep.responses.len > 0:
    result.add "<h3 class=\"docs-ref-subheading\">Responses</h3>"
    for resp in ep.responses:
      if not resp.isError and resp.hasSchema:
        result.add "<div class=\"docs-api-resp-block\"><div class=\"docs-api-resp-head\">" &
          badgeHtml(statusBadgeClass(resp.status), resp.status) &
          "<span>" & inlineCodeHtml(resp.description) & "</span></div>" &
          renderSchemaTreeHtml(resp.schemaTree) & "</div>"
  if ep.errorResponses.len > 0:
    result.add "<h3 class=\"docs-ref-subheading\">Error Matrix</h3><div class=\"docs-ref-table-wrap\">" &
      "<table class=\"docs-ref-table docs-api-error-table\"><thead><tr><th>Status</th><th>Description</th><th>Headers</th></tr></thead><tbody>"
    for err in ep.errorResponses:
      var hdrNames: seq[string] = @[]
      for h in err.headers: hdrNames.add h.name
      result.add "<tr><td>" & badgeHtml(statusBadgeClass(err.status), err.status) &
        "</td><td>" & escapeHtml(err.description) & "</td><td>" &
        escapeHtml(if hdrNames.len > 0: hdrNames.join(", ") else: "—") & "</td></tr>"
    result.add "</tbody></table></div>"
  result.add "</section>"

proc richApiRailHtml(vm: ApiReferenceVM; eps: seq[ApiRichEndpointView]): string =
  result = "<aside class=\"docs-ref-rail " & apiSamplesClass & "\" aria-label=\"Code Examples and Responses\">"
  let curLang = vm.selectedSampleLang.val
  for ep in eps:
    result.add "<div class=\"" & apiSampleGroupClass & "\" " & apiAnchorAttr & "=\"" &
      escapeAttr(ep.anchorId) & "\">"
    result.add "<div class=\"docs-ref-code-card\"><div class=\"docs-ref-code-card-head\">" &
      "<span class=\"docs-ref-code-card-label docs-no-ligatures\">" &
      escapeHtml(ep.methodUpper & " " & ep.path) & "</span>" &
      "<button type=\"button\" class=\"docs-ref-btn-copy\" data-api-copy=\"" &
      escapeAttr(ep.anchorId) & "\">Copy</button></div>"
    result.add "<div class=\"docs-ref-segmented docs-api-lang-tabs\" role=\"tablist\">"
    for l in ApiSampleLang:
      result.add "<button type=\"button\" class=\"docs-ref-seg-btn\" role=\"tab\" aria-selected=\"" &
        (if l == curLang: "true" else: "false") & "\" data-api-lang=\"" & langToString(l) & "\">" &
        escapeHtml(langLabel(l)) & "</button>"
    result.add "</div>"
    var chosenSample = if ep.samples.len > 0: ep.samples[0] else: ApiCodeSample()
    for s in ep.samples:
      if s.label == langLabel(curLang):
        chosenSample = s
        break
    result.add "<pre class=\"docs-ref-code-pre\"><code class=\"language-" &
      escapeAttr(chosenSample.lang) & "\">" & escapeHtml(chosenSample.code) & "</code></pre></div>"

    if ep.responses.len > 0:
      result.add "<div class=\"docs-ref-code-card docs-api-response-card\">" &
        "<div class=\"docs-ref-code-card-head\"><span class=\"docs-ref-code-card-label\">Response</span>" &
        "<button type=\"button\" class=\"docs-ref-btn-copy\" data-api-resp-copy=\"" &
        escapeAttr(ep.anchorId) & "\">Copy</button></div>" &
        "<div class=\"docs-ref-segmented docs-api-status-tabs\" role=\"tablist\">"
      var activeResp = ep.responses[0]
      for resp in ep.responses:
        let isAct = resp.status == ep.activeResponseStatus
        if isAct: activeResp = resp
        result.add "<button type=\"button\" class=\"docs-ref-seg-btn docs-tabular\" role=\"tab\" aria-selected=\"" &
          (if isAct: "true" else: "false") & "\" data-api-op=\"" & escapeAttr(ep.anchorId) &
          "\" data-api-status=\"" & escapeAttr(resp.status) & "\">" & escapeHtml(resp.status) & "</button>"
      result.add "</div>"
      if activeResp.isSse and activeResp.sseEvents.len > 0:
        result.add "<div class=\"docs-api-sse-stream\">"
        for idx, ev in activeResp.sseEvents:
          if ep.ssePlaybackIndex >= 0 and idx > ep.ssePlaybackIndex: continue
          result.add "<div class=\"docs-api-sse-frame\"><div class=\"docs-api-sse-frame-head\">" &
            badgeHtml("docs-badge-mcp-tool", "event: " & ev.eventName)
          if ev.summary.len > 0:
            result.add "<span>" & escapeHtml(ev.summary) & "</span>"
          result.add "</div><pre class=\"docs-ref-code-pre\"><code class=\"language-json\">" &
            escapeHtml("data: " & ev.exampleJson) & "</code></pre></div>"
        result.add "</div>"
      else:
        let bodyTxt = if activeResp.exampleJson.len > 0: activeResp.exampleJson else: "{}"
        result.add "<pre class=\"docs-ref-code-pre\"><code class=\"language-json\">" &
          escapeHtml(bodyTxt) & "</code></pre>"
      result.add "</div>"
    result.add "</div>"
  result.add "</aside>"

proc renderApiReferenceHtml*(vm: ApiReferenceVM; sidebarExtrasHtml = ""): string =
  let groups = vm.tagGroups.val
  let eps = vm.visibleEndpoints.val
  result = "<div class=\"" & apiRichLayoutClass & "\" data-ref-kind=\"api\">"
  if vm.errors.len > 0:
    result.add "<div class=\"" & apiErrorClass & "\">This API spec could not be fully parsed: " &
      escapeHtml(vm.errors.join("; ")) & "</div>"
  result.add richApiNavHtml(vm, groups, sidebarExtrasHtml)
  result.add "<div class=\"docs-ref-main " & apiContentClass & "\">"
  for ep in eps:
    result.add richEndpointHtml(ep)
  result.add "</div>"
  result.add richApiRailHtml(vm, eps)
  result.add "</div>"
