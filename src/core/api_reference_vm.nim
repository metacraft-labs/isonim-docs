## isonim-docs Layer 3 — API reference ViewModel (M7 + SOTA OpenAPI 3.1/3.2 upgrade).
##
## Preserves 100% backward compatibility with M7 `ApiReferenceViewModel`,
## `buildApiReferenceViewModel`, `operationAnchorId`, `operationAnchorIds`,
## `methodClass`, and `schemaTypeLabel`, while layering the reactive
## `ApiReferenceVM` with IsoNim `Signal[T]` / `Memo[T]`, shared
## `schema_tree_vm`, 6-language SDK synthesis (cURL, JS, TS, Python, Go, Nim),
## auth & error matrices, SSE stream playback, and the opt-in sandboxed Try-It
## execution seam.

import std/[strutils, tables, sets]
import isonim/core/[signals, computation]
export signals, computation
import isonim/content/anchors
import ./openapi
import ./schema_tree_vm
import ./routes

type
  # --- Backward-compatible M7 snapshot ViewModel types --------------------
  ApiParamRow* = object
    name*: string
    location*: string
    typ*: string
    required*: bool
    deprecated*: bool
    description*: string

  ApiResponseRow* = object
    status*: string
    description*: string
    typ*: string
    schema*: OpenApiSchema

  ApiCodeSample* = object
    label*: string   ## "curl" / "JavaScript" / "TypeScript" / "Python" / "Go" / "Nim"
    lang*: string    ## code-fence language class hint
    code*: string

  ApiEndpointViewModel* = object
    anchorId*: string
    methodUpper*: string
    methodClass*: string
    path*: string
    summary*: string
    description*: string
    parameters*: seq[ApiParamRow]
    requestBody*: OpenApiRequestBody
    responses*: seq[ApiResponseRow]
    samples*: seq[ApiCodeSample]

  ApiNavEntry* = object
    anchorId*: string
    methodUpper*: string
    methodClass*: string
    path*: string
    summary*: string
    tag*: string
    deprecated*: bool

  ApiReferenceViewModel* = object
    title*: string
    description*: string
    navEntries*: seq[ApiNavEntry]
    endpoints*: seq[ApiEndpointViewModel]
    errors*: seq[string]

  # --- Reactive SOTA OpenAPI 3.1/3.2 ViewModel types ----------------------
  ApiSampleLang* = enum
    aslCurl
    aslJavaScript
    aslTypeScript
    aslPython
    aslGo
    aslNim

  ApiStorageGet* = proc(key: string): string {.closure.}
  ApiStorageSet* = proc(key, value: string) {.closure.}

  ApiTagGroup* = object
    name*: string
    description*: string
    externalDocsUrl*: string
    isActive*: bool
    entries*: seq[ApiNavEntry]

  ApiAuthBadge* = object
    schemeName*: string
    label*: string
    scopes*: seq[string]

  ApiRichResponseView* = object
    status*: string
    description*: string
    contentType*: string
    headers*: seq[OpenApiHeaderSpec]
    hasSchema*: bool
    schemaTree*: SchemaTreeViewModel
    exampleJson*: string
    isSse*: bool
    sseEvents*: seq[OpenApiSseEvent]
    isError*: bool

  ApiRichEndpointView* = object
    anchorId*: string
    operationId*: string
    methodUpper*: string
    methodClass*: string
    badgeClass*: string
    path*: string
    tags*: seq[string]
    summary*: string
    description*: string
    deprecated*: bool
    deprecatedReason*: string
    rateLimitNotes*: string
    isPublic*: bool
    authBadges*: seq[ApiAuthBadge]
    parameters*: seq[ApiParamRow]
    hasRequestBody*: bool
    requestRequired*: bool
    requestDescription*: string
    requestMediaTypes*: seq[string]
    activeMediaType*: string
    requestTree*: SchemaTreeViewModel
    responses*: seq[ApiRichResponseView]
    errorResponses*: seq[ApiRichResponseView]
    activeResponseStatus*: string
    samples*: seq[ApiCodeSample]
    hasSse*: bool
    ssePlaybackIndex*: int

  ApiReferenceVM* = ref object
    spec*: OpenApiSpec
    fallbackTitle*: string
    errors*: seq[string]
    tryItEnabled*: bool
    # 10 reactive state signals per openapi-rest-reference.org
    activeTag*: Signal[string]
    endpointQuery*: Signal[string]
    activeOperationAnchor*: Signal[string]
    selectedSampleLang*: Signal[ApiSampleLang]
    selectedResponseStatus*: Signal[Table[string, string]]
    selectedMediaType*: Signal[Table[string, string]]
    expandedSchemaNodes*: Signal[HashSet[string]]
    selectedUnionBranches*: Signal[Table[string, int]]
    ssePlaybackCursor*: Signal[Table[string, int]]
    tryItState*: Signal[Table[string, ApiTryItState]]
    # Derived memos
    tagGroups*: Memo[seq[ApiTagGroup]]
    visibleEndpoints*: Memo[seq[ApiRichEndpointView]]
    storageGet: ApiStorageGet
    storageSet: ApiStorageSet
    httpExecutor: ApiHttpExecutor

const
  apiLangStorageKey* = "isonim-docs-api-lang"
  apiSchemaAnchorPrefix* = "api-schema-"
  forbiddenFetchHeaders* = ["cookie", "host", "origin", "referer", "dnt", "te", "trailer", "upgrade"]

proc methodClass*(httpMethod: string): string =
  "docs-api-method-" & httpMethod.toLowerAscii()

proc methodBadgeClass*(httpMethod: string): string =
  case httpMethod.toLowerAscii()
  of "get": "docs-badge-get"
  of "post": "docs-badge-post"
  of "put": "docs-badge-put"
  of "patch": "docs-badge-patch"
  of "delete": "docs-badge-delete"
  else: "docs-badge-optional"

proc schemaTypeLabel*(schema: OpenApiSchema): string =
  if schema == nil: return ""
  if schema.refName.len > 0: return schema.refName
  if schema.typ == "array" and schema.items != nil:
    return schemaTypeLabel(schema.items) & "[]"
  result = schema.typ
  if schema.format.len > 0:
    result = (if result.len > 0: result else: "value") & " (" & schema.format & ")"

proc schemaTypeLabel*(node: JsonSchemaNode): string =
  schemaKindLabel(node)

proc langToString*(l: ApiSampleLang): string =
  case l
  of aslCurl: "curl"
  of aslJavaScript: "javascript"
  of aslTypeScript: "typescript"
  of aslPython: "python"
  of aslGo: "go"
  of aslNim: "nim"

proc langFromString*(s: string): ApiSampleLang =
  case s.toLowerAscii()
  of "javascript", "js": aslJavaScript
  of "typescript", "ts": aslTypeScript
  of "python", "py": aslPython
  of "go", "golang": aslGo
  of "nim": aslNim
  else: aslCurl

proc langLabel*(l: ApiSampleLang): string =
  case l
  of aslCurl: "curl"
  of aslJavaScript: "JavaScript"
  of aslTypeScript: "TypeScript"
  of aslPython: "Python"
  of aslGo: "Go"
  of aslNim: "Nim"

# --- Code-sample synthesis (M7 legacy + SOTA 6-language union-aware) ------

proc sampleValueForType(schema: OpenApiSchema): string =
  if schema == nil: return "null"
  case schema.typ
  of "string": "\"string\""
  of "integer", "number": "0"
  of "boolean": "true"
  of "array": "[]"
  else:
    if schema.refName.len > 0 or schema.typ == "object": "{ }" else: "null"

proc sampleRequestJson(schema: OpenApiSchema): string =
  if schema == nil: return "{}"
  if schema.properties.len == 0: return "{}"
  var parts: seq[string] = @[]
  for p in schema.properties:
    parts.add "\"" & p.name & "\": " & sampleValueForType(p.schema)
  "{ " & parts.join(", ") & " }"

proc buildCurlSample(baseUrl: string; endpoint: ApiEndpointViewModel;
                      requestBody: OpenApiRequestBody): ApiCodeSample =
  let url = baseUrl & endpoint.path
  var code = "curl -X " & endpoint.methodUpper & " \"" & url & "\""
  if requestBody.present:
    code.add " \\\n  -H \"Content-Type: application/json\""
    code.add " \\\n  -d '" & sampleRequestJson(requestBody.schema) & "'"
  ApiCodeSample(label: "curl", lang: "bash", code: code)

proc buildJavaScriptSample(baseUrl: string; endpoint: ApiEndpointViewModel;
                            requestBody: OpenApiRequestBody): ApiCodeSample =
  let url = baseUrl & endpoint.path
  var code = "const res = await fetch(\"" & url & "\", {\n"
  code.add "  method: \"" & endpoint.methodUpper & "\""
  if requestBody.present:
    code.add ",\n  headers: { \"Content-Type\": \"application/json\" }"
    code.add ",\n  body: JSON.stringify(" & sampleRequestJson(requestBody.schema) & ")"
  code.add "\n});\nconst data = await res.json();"
  ApiCodeSample(label: "JavaScript", lang: "javascript", code: code)

proc buildPythonSample(baseUrl: string; endpoint: ApiEndpointViewModel;
                        requestBody: OpenApiRequestBody): ApiCodeSample =
  let url = baseUrl & endpoint.path
  var code = "import requests\n\nresp = requests." & endpoint.methodUpper.toLowerAscii() &
    "(\"" & url & "\""
  if requestBody.present:
    code.add ", json=" & sampleRequestJson(requestBody.schema)
  code.add ")\ndata = resp.json()"
  ApiCodeSample(label: "Python", lang: "python", code: code)

proc synthesizeRichSamples*(baseUrl: string; op: OpenApiOperation;
                            bodyJson: string; contentType: string;
                            hasAuth: bool; authToken = "";
                            revealSecrets = false): seq[ApiCodeSample] =
  let url = baseUrl & op.path
  let meth = op.httpMethod.toUpperAscii()
  let hasBody = op.requestBody.present
  let ct = if contentType.len > 0: contentType else: "application/json"
  let tokenDisplay =
    if revealSecrets and authToken.len > 0: authToken
    else: "$API_TOKEN"
  let compactBody = bodyJson.replace("\n", " ").replace("  ", " ").strip()

  # 1. cURL
  var curlCode = "curl -X " & meth & " \\\n  \"" & url & "\""
  if hasAuth:
    curlCode.add " \\\n  -H \"Authorization: Bearer " & tokenDisplay & "\""
  if hasBody:
    curlCode.add " \\\n  -H \"Content-Type: " & ct & "\""
    curlCode.add " \\\n  -d '" & bodyJson.replace("'", "'\\''") & "'"
  result.add ApiCodeSample(label: "curl", lang: "bash", code: curlCode)

  # 2. JavaScript
  var jsCode = "const res = await fetch(\"" & url & "\", {\n  method: \"" & meth & "\""
  if hasAuth or hasBody:
    var hdrs: seq[string] = @[]
    if hasAuth: hdrs.add "\"Authorization\": `Bearer ${process.env.API_TOKEN}`"
    if hasBody: hdrs.add "\"Content-Type\": \"" & ct & "\""
    jsCode.add ",\n  headers: { " & hdrs.join(", ") & " }"
  if hasBody:
    jsCode.add ",\n  body: JSON.stringify(" & bodyJson & ")"
  jsCode.add "\n});\nconst data = await res.json();"
  result.add ApiCodeSample(label: "JavaScript", lang: "javascript", code: jsCode)

  # 3. TypeScript
  var tsCode = "const response: Response = await fetch(\"" & url & "\", {\n  method: \"" & meth & "\""
  if hasAuth or hasBody:
    var hdrs: seq[string] = @[]
    if hasAuth: hdrs.add "\"Authorization\": `Bearer ${process.env.API_TOKEN}`"
    if hasBody: hdrs.add "\"Content-Type\": \"" & ct & "\""
    tsCode.add ",\n  headers: { " & hdrs.join(", ") & " }"
  if hasBody:
    tsCode.add ",\n  body: JSON.stringify(" & bodyJson & ")"
  tsCode.add "\n});\nif (!response.ok) throw new Error(`HTTP ${response.status}`);\nconst data: unknown = await response.json();"
  result.add ApiCodeSample(label: "TypeScript", lang: "typescript", code: tsCode)

  # 4. Python
  var pyCode = "import os, requests\n\n"
  if hasAuth:
    pyCode.add "headers = {\"Authorization\": f\"Bearer {os.environ['API_TOKEN']}\"}\n"
  pyCode.add "resp = requests." & op.httpMethod.toLowerAscii() & "(\"" & url & "\""
  if hasAuth: pyCode.add ", headers=headers"
  if hasBody: pyCode.add ", json=" & bodyJson
  pyCode.add ")\nresp.raise_for_status()\ndata = resp.json()"
  result.add ApiCodeSample(label: "Python", lang: "python", code: pyCode)

  # 5. Go
  var goCode = "req, err := http.NewRequest(\"" & meth & "\", \"" & url & "\", " &
    (if hasBody: "strings.NewReader(`" & compactBody & "`)" else: "nil") & ")\n"
  if hasAuth:
    goCode.add "req.Header.Set(\"Authorization\", \"Bearer \" + os.Getenv(\"API_TOKEN\"))\n"
  if hasBody:
    goCode.add "req.Header.Set(\"Content-Type\", \"" & ct & "\")\n"
  goCode.add "resp, err := http.DefaultClient.Do(req)"
  result.add ApiCodeSample(label: "Go", lang: "go", code: goCode)

  # 6. Nim
  var nimCode = "import std/[httpclient, json, os]\n\nlet client = newHttpClient()\n"
  if hasAuth:
    nimCode.add "client.headers[\"Authorization\"] = \"Bearer \" & getEnv(\"API_TOKEN\")\n"
  if hasBody:
    nimCode.add "client.headers[\"Content-Type\"] = \"" & ct & "\"\n"
    nimCode.add "let body = \"\"\"\n" & bodyJson & "\n\"\"\"\n"
    nimCode.add "let resp = client.request(\"" & url & "\", httpMethod = Http" &
      op.httpMethod.capitalizeAscii() & ", body = body)\n"
  else:
    nimCode.add "let resp = client.request(\"" & url & "\", httpMethod = Http" &
      op.httpMethod.capitalizeAscii() & ")\n"
  nimCode.add "echo parseJson(resp.body)"
  result.add ApiCodeSample(label: "Nim", lang: "nim", code: nimCode)

# --- Anchors & Cross-Link Index -------------------------------------------

proc operationAnchorId*(reg: var AnchorIdRegistry; op: OpenApiOperation): string =
  let base =
    if op.operationId.len > 0: op.operationId
    else: op.httpMethod & " " & op.path
  "operation-" & reg.nextId(base)

proc operationAnchorIds*(spec: OpenApiSpec): seq[string] =
  var reg = newAnchorIdRegistry()
  for op in spec.operations:
    result.add operationAnchorId(reg, op)

proc addApiIndexEntries*(index: var Table[string, string]; spec: OpenApiSpec;
                         routePath: string) =
  var reg = newAnchorIdRegistry()
  for op in spec.operations:
    let anchor = operationAnchorId(reg, op)
    let href = routeUrl(routePath & "#" & anchor)
    if op.operationId.len > 0 and not index.hasKey(op.operationId):
      index[op.operationId] = href
    let methPath = op.httpMethod.toUpperAscii() & " " & op.path
    if not index.hasKey(methPath):
      index[methPath] = href

# --- M7 Legacy Snapshot Constructor (preserved 100% intact) ---------------

proc buildApiReferenceViewModel*(ingest: OpenApiIngest; fallbackTitle: string = ""):
    ApiReferenceViewModel =
  let spec = ingest.spec
  result.title = if spec.title.len > 0: spec.title else: fallbackTitle
  result.description = spec.description
  result.errors = ingest.errors

  let baseUrl = if spec.servers.len > 0: spec.servers[0] else: ""

  var reg = newAnchorIdRegistry()
  for op in spec.operations:
    var ep = ApiEndpointViewModel(
      anchorId: operationAnchorId(reg, op),
      methodUpper: op.httpMethod.toUpperAscii(),
      methodClass: methodClass(op.httpMethod),
      path: op.path,
      summary: op.summary,
      description: op.description,
      requestBody: op.requestBody)

    for p in op.parameters:
      ep.parameters.add ApiParamRow(
        name: p.name, location: p.location,
        typ: schemaTypeLabel(p.schema), required: p.required,
        deprecated: p.deprecated, description: p.description)

    for r in op.responses:
      ep.responses.add ApiResponseRow(
        status: r.statusCode, description: r.description,
        typ: schemaTypeLabel(r.schema), schema: r.schema)

    ep.samples.add buildCurlSample(baseUrl, ep, op.requestBody)
    ep.samples.add buildJavaScriptSample(baseUrl, ep, op.requestBody)
    ep.samples.add buildPythonSample(baseUrl, ep, op.requestBody)

    let primaryTag = if op.tags.len > 0: op.tags[0] else: "General"
    result.navEntries.add ApiNavEntry(
      anchorId: ep.anchorId, methodUpper: ep.methodUpper,
      methodClass: ep.methodClass, path: ep.path, summary: ep.summary,
      tag: primaryTag, deprecated: op.deprecated)
    result.endpoints.add ep

# --- Reactive SOTA ApiReferenceVM -----------------------------------------

proc formatAuthBadges(spec: OpenApiSpec; op: OpenApiOperation): tuple[isPublic: bool, badges: seq[ApiAuthBadge]] =
  let reqs = if op.securityExplicit: op.security else: spec.defaultSecurity
  if op.securityExplicit and reqs.len == 0:
    return (true, @[])
  if reqs.len == 0:
    return (true, @[])

  var schemeMap = initTable[string, OpenApiSecurityScheme]()
  for s in spec.securitySchemes: schemeMap[s.name] = s

  for req in reqs:
    for (sName, scopes) in req.schemes:
      var lbl = sName
      if schemeMap.hasKey(sName):
        let sc = schemeMap[sName]
        case sc.kind
        of oskHttp:
          lbl = sc.scheme.toUpperAscii()
          if sc.bearerFormat.len > 0: lbl.add " " & sc.bearerFormat
        of oskApiKey:
          lbl = "API KEY (" & (if sc.paramName.len > 0: sc.paramName else: sc.name) & ")"
        of oskOAuth2:
          lbl = "OAUTH2" & (if scopes.len > 0: ": " & scopes.join(", ") else: "")
        of oskOpenIdConnect:
          lbl = "OIDC"
      result.badges.add ApiAuthBadge(schemeName: sName, label: lbl, scopes: scopes)

proc isForbiddenFetchHeader*(name: string): bool =
  let low = name.strip().toLowerAscii()
  if low in forbiddenFetchHeaders: return true
  if low.startsWith("sec-") or low.startsWith("proxy-"): return true
  false

proc isOriginAllowed*(spec: OpenApiSpec; baseUrl: string): bool =
  if spec.servers.len == 0: return false
  let clean = baseUrl.strip(trailing = true, chars = {'/'})
  for s in spec.servers:
    if s.strip(trailing = true, chars = {'/'}) == clean:
      return true
  false

proc opMatchesQuery(op: OpenApiOperation; qLower: string): bool =
  if qLower.len == 0: return true
  if qLower in op.httpMethod.toLowerAscii(): return true
  if qLower in op.path.toLowerAscii(): return true
  if qLower in op.summary.toLowerAscii(): return true
  if qLower in op.description.toLowerAscii(): return true
  if qLower in op.operationId.toLowerAscii(): return true
  for t in op.tags:
    if qLower in t.toLowerAscii(): return true
  for p in op.parameters:
    if qLower in p.name.toLowerAscii(): return true
  false

proc newApiReferenceVM*(ingest: OpenApiIngest; fallbackTitle: string = "";
                        tryItEnabled: bool = false;
                        storageGet: ApiStorageGet = nil;
                        storageSet: ApiStorageSet = nil;
                        httpExecutor: ApiHttpExecutor = nil): ApiReferenceVM =
  let initLang =
    if not storageGet.isNil: langFromString(storageGet(apiLangStorageKey))
    else: aslCurl
  var firstAnchor = ""
  if ingest.spec.operations.len > 0:
    var reg = newAnchorIdRegistry()
    firstAnchor = operationAnchorId(reg, ingest.spec.operations[0])

  result = ApiReferenceVM(
    spec: ingest.spec,
    fallbackTitle: fallbackTitle,
    errors: ingest.errors,
    tryItEnabled: tryItEnabled,
    activeTag: createSignal(""),
    endpointQuery: createSignal(""),
    activeOperationAnchor: createSignal(firstAnchor),
    selectedSampleLang: createSignal(initLang),
    selectedResponseStatus: createSignal(initTable[string, string]()),
    selectedMediaType: createSignal(initTable[string, string]()),
    expandedSchemaNodes: createSignal(initHashSet[string]()),
    selectedUnionBranches: createSignal(initTable[string, int]()),
    ssePlaybackCursor: createSignal(initTable[string, int]()),
    tryItState: createSignal(initTable[string, ApiTryItState]()),
    storageGet: storageGet,
    storageSet: storageSet,
    httpExecutor: httpExecutor)

  let vm = result
  result.tagGroups = createMemo(proc(): seq[ApiTagGroup] =
    var reg = newAnchorIdRegistry()
    var tagMeta = initTable[string, OpenApiTag]()
    for t in vm.spec.tags: tagMeta[t.name] = t

    var order: seq[string] = @[]
    var buckets = initTable[string, seq[ApiNavEntry]]()
    for op in vm.spec.operations:
      let anchor = operationAnchorId(reg, op)
      let tag = if op.tags.len > 0: op.tags[0] else: "Endpoints"
      if not buckets.hasKey(tag):
        order.add tag
        buckets[tag] = @[]
      buckets[tag].add ApiNavEntry(
        anchorId: anchor,
        methodUpper: op.httpMethod.toUpperAscii(),
        methodClass: methodClass(op.httpMethod),
        path: op.path,
        summary: op.summary,
        tag: tag,
        deprecated: op.deprecated)

    let curTag = vm.activeTag.val
    for tName in order:
      let meta = tagMeta.getOrDefault(tName, OpenApiTag(name: tName))
      result.add ApiTagGroup(
        name: tName,
        description: meta.description,
        externalDocsUrl: meta.externalDocsUrl,
        isActive: curTag == tName,
        entries: buckets[tName])
  )

  result.visibleEndpoints = createMemo(proc(): seq[ApiRichEndpointView] =
    var reg = newAnchorIdRegistry()
    let tagFilter = vm.activeTag.val
    let qLower = vm.endpointQuery.val.strip().toLowerAscii()
    let expanded = vm.expandedSchemaNodes.val
    let branches = vm.selectedUnionBranches.val
    let selStatusMap = vm.selectedResponseStatus.val
    let selMediaMap = vm.selectedMediaType.val
    let sseCursors = vm.ssePlaybackCursor.val
    let tryIts = vm.tryItState.val
    let baseUrl = if vm.spec.servers.len > 0: vm.spec.servers[0] else: ""

    for op in vm.spec.operations:
      let anchor = operationAnchorId(reg, op)
      let opTags = if op.tags.len > 0: op.tags else: @["Endpoints"]
      if tagFilter.len > 0 and tagFilter notin opTags: continue
      if not opMatchesQuery(op, qLower): continue

      let (isPublic, authBadges) = formatAuthBadges(vm.spec, op)
      var paramRows: seq[ApiParamRow] = @[]
      for p in op.parameters:
        let tLabel = if p.schemaNode != nil: schemaKindLabel(p.schemaNode)
                     else: schemaTypeLabel(p.schema)
        paramRows.add ApiParamRow(
          name: p.name, location: p.location, typ: tLabel,
          required: p.required, deprecated: p.deprecated, description: p.description)

      var reqMediaNames: seq[string] = @[]
      for mt in op.requestMediaTypes: reqMediaNames.add mt.contentType
      let activeCt =
        if selMediaMap.hasKey(anchor) and selMediaMap[anchor] in reqMediaNames: selMediaMap[anchor]
        elif reqMediaNames.len > 0: reqMediaNames[0]
        else: op.requestBody.contentType

      var activeReqNode: JsonSchemaNode = op.requestBody.schemaNode
      var activeReqExample = ""
      for mt in op.requestMediaTypes:
        if mt.contentType == activeCt:
          activeReqNode = mt.schemaNode
          activeReqExample = mt.exampleJson
          break

      let bodyJson =
        if activeReqNode != nil: synthesizeSampleJson(activeReqNode, branches)
        elif activeReqExample.len > 0: activeReqExample
        else: "{}"

      var responses: seq[ApiRichResponseView] = @[]
      var errorResponses: seq[ApiRichResponseView] = @[]
      var defaultStatus = ""
      var opHasSse = false

      for resp in op.responses:
        let isErr = resp.statusCode.startsWith("4") or resp.statusCode.startsWith("5")
        if defaultStatus.len == 0 and resp.statusCode.startsWith("2"):
          defaultStatus = resp.statusCode
        var chosenMt = OpenApiMediaType()
        var hasMt = false
        if resp.mediaTypes.len > 0:
          chosenMt = resp.mediaTypes[0]
          hasMt = true
          for mt in resp.mediaTypes:
            if mt.contentType == "text/event-stream":
              chosenMt = mt
              break
        let isSse = chosenMt.contentType.toLowerAscii().startsWith("text/event-stream") or
                    chosenMt.sseEvents.len > 0
        if isSse: opHasSse = true
        let exJson =
          if hasMt and chosenMt.exampleJson.len > 0: chosenMt.exampleJson
          elif hasMt and chosenMt.schemaNode != nil: synthesizeSampleJson(chosenMt.schemaNode, branches)
          else: ""
        var rv = ApiRichResponseView(
          status: resp.statusCode,
          description: resp.description,
          contentType: (if hasMt: chosenMt.contentType else: resp.contentType),
          headers: resp.headers,
          hasSchema: hasMt and chosenMt.schemaNode != nil,
          exampleJson: exJson,
          isSse: isSse,
          sseEvents: chosenMt.sseEvents,
          isError: isErr)
        if rv.hasSchema:
          rv.schemaTree = resolveSchemaTree(chosenMt.schemaNode, expanded, branches, apiSchemaAnchorPrefix)
        responses.add rv
        if isErr: errorResponses.add rv

      if defaultStatus.len == 0 and responses.len > 0:
        defaultStatus = responses[0].status
      let activeStatus = selStatusMap.getOrDefault(anchor, defaultStatus)

      let tis = tryIts.getOrDefault(anchor, ApiTryItState())
      let samples = synthesizeRichSamples(
        baseUrl, op, bodyJson, activeCt,
        hasAuth = not isPublic,
        authToken = tis.draft.authToken,
        revealSecrets = tis.revealSecretsInSnippet)

      var ep = ApiRichEndpointView(
        anchorId: anchor,
        operationId: op.operationId,
        methodUpper: op.httpMethod.toUpperAscii(),
        methodClass: methodClass(op.httpMethod),
        badgeClass: methodBadgeClass(op.httpMethod),
        path: op.path,
        tags: opTags,
        summary: op.summary,
        description: op.description,
        deprecated: op.deprecated,
        deprecatedReason: op.deprecatedReason,
        rateLimitNotes: op.rateLimitNotes,
        isPublic: isPublic,
        authBadges: authBadges,
        parameters: paramRows,
        hasRequestBody: op.requestBody.present,
        requestRequired: op.requestBody.required,
        requestDescription: op.requestBody.description,
        requestMediaTypes: reqMediaNames,
        activeMediaType: activeCt,
        responses: responses,
        errorResponses: errorResponses,
        activeResponseStatus: activeStatus,
        samples: samples,
        hasSse: opHasSse,
        ssePlaybackIndex: sseCursors.getOrDefault(anchor, -1))
      if activeReqNode != nil:
        ep.requestTree = resolveSchemaTree(activeReqNode, expanded, branches, apiSchemaAnchorPrefix)
      result.add ep
  )

proc title*(vm: ApiReferenceVM): string =
  if vm.spec.title.len > 0: vm.spec.title else: vm.fallbackTitle

proc setSampleLang*(vm: ApiReferenceVM; lang: ApiSampleLang) =
  vm.selectedSampleLang.val = lang
  if not vm.storageSet.isNil:
    vm.storageSet(apiLangStorageKey, langToString(lang))

proc selectResponseStatus*(vm: ApiReferenceVM; opAnchor, status: string) =
  var m = vm.selectedResponseStatus.val
  m[opAnchor] = status
  vm.selectedResponseStatus.val = m

proc selectMediaType*(vm: ApiReferenceVM; opAnchor, mediaType: string) =
  var m = vm.selectedMediaType.val
  m[opAnchor] = mediaType
  vm.selectedMediaType.val = m

proc selectUnionBranch*(vm: ApiReferenceVM; schemaPath: string; branchIdx: int) =
  var m = vm.selectedUnionBranches.val
  m[schemaPath] = branchIdx
  vm.selectedUnionBranches.val = m

proc advanceSsePlayback*(vm: ApiReferenceVM; opAnchor: string; totalEvents: int) =
  if totalEvents <= 0: return
  var m = vm.ssePlaybackCursor.val
  let cur = m.getOrDefault(opAnchor, -1)
  m[opAnchor] = if cur + 1 >= totalEvents: -1 else: cur + 1
  vm.ssePlaybackCursor.val = m

proc updateTryItDraft*(vm: ApiReferenceVM; opAnchor: string; draft: ApiTryItRequest) =
  var m = vm.tryItState.val
  var st = m.getOrDefault(opAnchor, ApiTryItState())
  st.draft = draft
  st.forbiddenHeaderWarnings = @[]
  for (hName, _) in draft.headers:
    if isForbiddenFetchHeader(hName):
      st.forbiddenHeaderWarnings.add "Header '" & hName &
        "' is forbidden by the browser Fetch specification and cannot be sent from browser Try-It."
  m[opAnchor] = st
  vm.tryItState.val = m

proc setRevealSecrets*(vm: ApiReferenceVM; opAnchor: string; reveal: bool) =
  var m = vm.tryItState.val
  var st = m.getOrDefault(opAnchor, ApiTryItState())
  st.revealSecretsInSnippet = reveal
  m[opAnchor] = st
  vm.tryItState.val = m

proc cancelTryIt*(vm: ApiReferenceVM; opAnchor: string) =
  var m = vm.tryItState.val
  var st = m.getOrDefault(opAnchor, ApiTryItState())
  st.inFlight = false
  st.cancelled = true
  st.requestSeq = st.requestSeq + 1
  m[opAnchor] = st
  vm.tryItState.val = m

proc dispatchTryIt*(vm: ApiReferenceVM; opAnchor: string) =
  ## Executes the Try-It draft via the injected `ApiHttpExecutor` continuation seam.
  ## Enforces origin lock (`spec.servers`) and drops stale/cancelled responses
  ## using `ApiTryItState.requestSeq`.
  if not vm.tryItEnabled or vm.httpExecutor.isNil: return
  var m = vm.tryItState.val
  var st = m.getOrDefault(opAnchor, ApiTryItState())
  if not isOriginAllowed(vm.spec, st.draft.serverBaseUrl):
    st.inFlight = false
    st.hasResponse = true
    st.lastResponse = ApiTryItResponse(
      ok: false,
      errorMessage: "Origin not allowed: target server must match one of spec.servers")
    m[opAnchor] = st
    vm.tryItState.val = m
    return

  let nextSeq = st.requestSeq + 1
  st.requestSeq = nextSeq
  st.inFlight = true
  st.cancelled = false
  m[opAnchor] = st
  vm.tryItState.val = m

  let reqCopy = st.draft
  vm.httpExecutor(reqCopy, proc(res: ApiTryItResponse) =
    var curMap = vm.tryItState.val
    var curSt = curMap.getOrDefault(opAnchor, ApiTryItState())
    if curSt.cancelled or curSt.requestSeq != nextSeq:
      return
    curSt.inFlight = false
    curSt.hasResponse = true
    curSt.lastResponse = res
    curMap[opAnchor] = curSt
    vm.tryItState.val = curMap
  )
