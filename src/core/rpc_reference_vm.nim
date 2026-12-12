## isonim-docs Layer 3 — Pure Reactive Headless ViewModel for JSON-RPC 2.0,
## Anthropic MCP, DAP, and OpenRPC 1.3 (`RpcMcpReferenceVM`).
##
## Imports ONLY `std/[strutils, tables, sets, algorithm]`,
## `isonim/core/[signals, computation]`, `isonim/content/anchors`,
## `./json_schema_ir`, `./schema_tree_vm`, `./rpc_ingest`, `./routes`.
## Zero DOM, CSS, or filesystem imports — dual-target (`nim c` & `nim js`).

import std/[strutils, tables, sets, algorithm]
import isonim/core/[signals, computation]
export signals, computation
import isonim/content/anchors
import ./json_schema_ir
import ./schema_tree_vm
import ./rpc_ingest
import ./routes

type
  RpcExampleDialect* = enum
    redWireJsonRpc
    redMcpTs
    redMcpPy
    redNim
    redCurlHttp

  RpcWirePane* = enum
    rwpRequest
    rwpResponse
    rwpError

  RpcStorageGet* = proc(key: string): string {.closure.}
  RpcStorageSet* = proc(key, value: string) {.closure.}

  RpcNamespaceGroup* = object
    name*: string
    count*: int
    isActive*: bool
    entries*: seq[tuple[anchorId: string, name: string, kind: RpcEntryKind, direction: RpcDirection]]

  RpcCodeExample* = object
    dialect*: RpcExampleDialect
    label*: string
    lang*: string
    code*: string

  RpcErrorRow* = object
    code*: int
    name*: string
    summary*: string
    description*: string
    retryable*: bool
    isStandard*: bool
    dataTree*: SchemaTreeViewModel
    hasDataSchema*: bool

  RpcEntryViewModel* = object
    anchorId*: string
    spec*: RpcEntrySpec
    hasInputSchema*: bool
    inputTree*: SchemaTreeViewModel
    hasOutputSchema*: bool
    outputTree*: SchemaTreeViewModel
    entryErrors*: seq[RpcErrorRow]
    wireRequest*: string
    wireResponse*: string
    wireError*: string
    sdkExamples*: seq[RpcCodeExample]

  RpcMcpReferenceVM* = ref object
    spec*: RpcReferenceSpec
    errors*: seq[string]
    # 10 reactive state signals per rpc-mcp-reference.org
    activeNamespace*: Signal[string]
    kindFilter*: Signal[set[RpcEntryKind]]
    directionFilter*: Signal[set[RpcDirection]]
    searchQuery*: Signal[string]
    activeEntryAnchor*: Signal[string]
    expandedSchemaNodes*: Signal[HashSet[string]]
    selectedUnionBranches*: Signal[Table[string, int]]
    selectedExampleDialect*: Signal[RpcExampleDialect]
    selectedWirePane*: Signal[RpcWirePane]
    selectedTransport*: Signal[RpcTransportKind]
    # Derived memos
    namespaceTree*: Memo[seq[RpcNamespaceGroup]]
    visibleEntries*: Memo[seq[RpcEntryViewModel]]
    errorCatalog*: Memo[seq[RpcErrorRow]]
    storageGet: RpcStorageGet
    storageSet: RpcStorageSet

const
  rpcDialectStorageKey* = "isonim-docs-rpc-dialect"
  rpcSchemaAnchorPrefix* = "rpc-schema-"

# --- Deterministic anchors & cross-links ----------------------------------

proc mintRpcEntryAnchor*(reg: var AnchorIdRegistry; entry: RpcEntrySpec): string =
  let base = if entry.name.len > 0: entry.name else: entry.id
  "rpc-" & reg.nextId(base)

proc rpcComponentAnchorId*(name: string): string =
  rpcSchemaAnchorPrefix & slugifyHeadingText(name)

proc rpcAnchorIds*(spec: RpcReferenceSpec): seq[string] =
  var reg = newAnchorIdRegistry()
  for e in spec.entries:
    result.add mintRpcEntryAnchor(reg, e)
  for c in spec.components:
    result.add rpcComponentAnchorId(c.name)

proc addRpcIndexEntries*(index: var Table[string, string]; spec: RpcReferenceSpec;
                         routePath: string) =
  var reg = newAnchorIdRegistry()
  for e in spec.entries:
    let anchor = mintRpcEntryAnchor(reg, e)
    let href = routeUrl(routePath & "#" & anchor)
    if e.name.len > 0 and not index.hasKey(e.name): index[e.name] = href
    if e.id.len > 0 and not index.hasKey(e.id): index[e.id] = href
    if e.namespace.len > 0 and e.name.len > 0:
      let q = e.namespace & "/" & e.name
      if not index.hasKey(q): index[q] = href

# --- Standard JSON-RPC 2.0 Error Catalog ----------------------------------

proc standardJsonRpcErrors*(): seq[RpcErrorSpec] =
  @[
    RpcErrorSpec(code: -32700, name: "ParseError", summary: "Invalid JSON was received by the server.", retryable: false),
    RpcErrorSpec(code: -32600, name: "InvalidRequest", summary: "The JSON sent is not a valid Request object.", retryable: false),
    RpcErrorSpec(code: -32601, name: "MethodNotFound", summary: "The method does not exist or is not available.", retryable: false),
    RpcErrorSpec(code: -32602, name: "InvalidParams", summary: "Invalid method parameter(s).", retryable: false),
    RpcErrorSpec(code: -32603, name: "InternalError", summary: "Internal JSON-RPC error.", retryable: true),
  ]

proc standardCodeOrder(code: int): int =
  case code
  of -32700: 0
  of -32600: 1
  of -32601: 2
  of -32602: 3
  of -32603: 4
  else: 100

proc toErrorRow(e: RpcErrorSpec; isStd: bool;
                expanded: HashSet[string];
                unionBranches: Table[string, int]): RpcErrorRow =
  result = RpcErrorRow(
    code: e.code,
    name: (if e.name.len > 0: e.name else: "Error" & $abs(e.code)),
    summary: e.summary,
    description: e.description,
    retryable: e.retryable,
    isStandard: isStd,
    hasDataSchema: e.dataSchema != nil)
  if e.dataSchema != nil:
    result.dataTree = resolveSchemaTree(e.dataSchema, expanded, unionBranches, rpcSchemaAnchorPrefix)

proc buildErrorCatalog(spec: RpcReferenceSpec;
                       expanded: HashSet[string];
                       unionBranches: Table[string, int]): seq[RpcErrorRow] =
  var byCode = initTable[int, tuple[spec: RpcErrorSpec, isStd: bool]]()
  for stdErr in standardJsonRpcErrors():
    byCode[stdErr.code] = (stdErr, true)
  for g in spec.globalErrors:
    let isStd = g.code in [-32700, -32600, -32601, -32602, -32603]
    byCode[g.code] = (g, isStd)
  for e in spec.entries:
    for err in e.errors:
      if not byCode.hasKey(err.code):
        let isStd = err.code in [-32700, -32600, -32601, -32602, -32603]
        byCode[err.code] = (err, isStd)

  var stdList: seq[RpcErrorSpec] = @[]
  var appList: seq[RpcErrorSpec] = @[]
  for _, v in byCode:
    if v.isStd: stdList.add v.spec
    else: appList.add v.spec

  stdList.sort(proc(a, b: RpcErrorSpec): int = cmp(standardCodeOrder(a.code), standardCodeOrder(b.code)))
  appList.sort(proc(a, b: RpcErrorSpec): int =
    if a.code < 0 and b.code < 0: cmp(abs(a.code), abs(b.code))
    elif a.code >= 0 and b.code >= 0: cmp(a.code, b.code)
    else: cmp(a.code, b.code))

  for e in stdList: result.add toErrorRow(e, true, expanded, unionBranches)
  for e in appList: result.add toErrorRow(e, false, expanded, unionBranches)

# --- Wire-Frame & Multi-SDK Example Synthesis -----------------------------

proc indentLines(s: string; spaces: int): string =
  let pad = " ".repeat(spaces)
  var parts = s.splitLines()
  for i in 0 ..< parts.len:
    parts[i] = pad & parts[i]
  parts.join("\n")

proc synthesizeParamsPayload(entry: RpcEntrySpec;
                             unionBranches: Table[string, int]): string =
  if entry.inputSchema == nil:
    if entry.kind == rekResource and entry.uriTemplate.len > 0:
      return "{\n  \"uri\": \"" & entry.uriTemplate & "\"\n}"
    return "{}"
  if entry.paramStructure == "by-position":
    var items: seq[string] = @[]
    for p in entry.inputSchema.properties:
      items.add "  " & synthesizeSampleJson(p.schema, unionBranches, depth = 1, pretty = false)
    if items.len == 0: return "[]"
    return "[\n" & items.join(",\n") & "\n]"
  else:
    synthesizeSampleJson(entry.inputSchema, unionBranches, depth = 0, pretty = true)

proc synthesizeWireRequest*(entry: RpcEntrySpec;
                            unionBranches: Table[string, int]): string =
  let isNotif = entry.kind in {rekNotification, rekEvent}
  let wireMethod =
    case entry.kind
    of rekTool: "tools/call"
    of rekResource: "resources/read"
    of rekPrompt: "prompts/get"
    else: entry.name
  let rawParams = synthesizeParamsPayload(entry, unionBranches)
  let paramsBody =
    case entry.kind
    of rekTool:
      "{\n  \"name\": \"" & entry.name & "\",\n  \"arguments\": " &
        indentLines(rawParams, 2).strip(leading = true, trailing = false) & "\n}"
    of rekPrompt:
      "{\n  \"name\": \"" & entry.name & "\",\n  \"arguments\": " &
        indentLines(rawParams, 2).strip(leading = true, trailing = false) & "\n}"
    else: rawParams

  var lines: seq[string] = @["{", "  \"jsonrpc\": \"2.0\","]
  if not isNotif:
    lines.add "  \"id\": 1,"
  lines.add "  \"method\": \"" & wireMethod & "\","
  lines.add "  \"params\": " & indentLines(paramsBody, 2).strip(leading = true, trailing = false)
  lines.add "}"
  lines.join("\n")

proc synthesizeWireResponse*(entry: RpcEntrySpec;
                             unionBranches: Table[string, int]): string =
  if entry.kind in {rekNotification, rekEvent}:
    return "// Notifications and events carry no response frame."
  let resultJson =
    if entry.outputSchema != nil:
      synthesizeSampleJson(entry.outputSchema, unionBranches, depth = 0, pretty = true)
    elif entry.kind == rekTool:
      "{\n  \"content\": [{ \"type\": \"text\", \"text\": \"ok\" }]\n}"
    else:
      "{}"
  "{\n  \"jsonrpc\": \"2.0\",\n  \"id\": 1,\n  \"result\": " &
    indentLines(resultJson, 2).strip(leading = true, trailing = false) & "\n}"

proc synthesizeWireError*(entry: RpcEntrySpec): string =
  let errCode = if entry.errors.len > 0: entry.errors[0].code else: -32602
  let errMsg = if entry.errors.len > 0 and entry.errors[0].summary.len > 0:
                 entry.errors[0].summary
               else: "Invalid params"
  "{\n  \"jsonrpc\": \"2.0\",\n  \"id\": 1,\n  \"error\": {\n    \"code\": " &
    $errCode & ",\n    \"message\": \"" & errMsg.replace("\"", "\\\"") & "\"\n  }\n}"

proc synthesizeSdkExamples*(entry: RpcEntrySpec; transport: RpcTransportKind;
                            unionBranches: Table[string, int]): seq[RpcCodeExample] =
  let wireReq = synthesizeWireRequest(entry, unionBranches)
  let rawParams = synthesizeParamsPayload(entry, unionBranches)

  let tsCode =
    case entry.kind
    of rekTool:
      "const res = await client.callTool({\n  name: \"" & entry.name &
        "\",\n  arguments: " & indentLines(rawParams, 2).strip(leading = true, trailing = false) & "\n});"
    of rekResource:
      "const res = await client.readResource({\n  uri: \"" & entry.uriTemplate & "\"\n});"
    of rekPrompt:
      "const prompt = await client.getPrompt({\n  name: \"" & entry.name &
        "\",\n  arguments: " & indentLines(rawParams, 2).strip(leading = true, trailing = false) & "\n});"
    else:
      "const res = await rpc.request(\"" & entry.name & "\", " & rawParams & ");"

  let pyCode =
    case entry.kind
    of rekTool:
      "result = await session.call_tool(\n    \"" & entry.name & "\",\n    arguments=" & rawParams & "\n)"
    of rekResource:
      "content = await session.read_resource(\"" & entry.uriTemplate & "\")"
    of rekPrompt:
      "prompt = await session.get_prompt(\"" & entry.name & "\", arguments=" & rawParams & ")"
    else:
      "result = await client.call(\"" & entry.name & "\", " & rawParams & ")"

  let nimCode =
    "let res = await client.call(\"" & entry.name & "\", parseJson(\"\"\"\n" &
      rawParams & "\n\"\"\"))"

  let compactWire = wireReq.replace("\n", " ").replace("  ", " ")
  let endpoint = if transport == rtSse: "https://mcp.example.com/sse"
                 else: "https://mcp.example.com/mcp"
  let curlCode =
    "curl -X POST \"" & endpoint & "\" \\\n" &
    "  -H \"Content-Type: application/json\" \\\n" &
    "  -H \"Accept: application/json, text/event-stream\" \\\n" &
    "  -d '" & compactWire.replace("'", "'\\''") & "'"

  @[
    RpcCodeExample(dialect: redWireJsonRpc, label: "Wire JSON-RPC", lang: "json", code: wireReq),
    RpcCodeExample(dialect: redMcpTs, label: "TypeScript", lang: "typescript", code: tsCode),
    RpcCodeExample(dialect: redMcpPy, label: "Python", lang: "python", code: pyCode),
    RpcCodeExample(dialect: redNim, label: "Nim", lang: "nim", code: nimCode),
    RpcCodeExample(dialect: redCurlHttp, label: "curl", lang: "bash", code: curlCode),
  ]

# --- Filtering & Search ---------------------------------------------------

proc schemaContainsText(node: JsonSchemaNode; qLower: string; depth = 0): bool =
  if node == nil or depth > 5: return false
  if qLower in node.title.toLowerAscii() or qLower in node.description.toLowerAscii():
    return true
  for p in node.properties:
    if qLower in p.name.toLowerAscii() or qLower in p.description.toLowerAscii():
      return true
    if schemaContainsText(p.schema, qLower, depth + 1):
      return true
  for v in node.variants:
    if schemaContainsText(v, qLower, depth + 1): return true
  false

proc entryMatchesSearch(e: RpcEntrySpec; qLower: string): bool =
  if qLower.len == 0: return true
  if qLower in e.name.toLowerAscii(): return true
  if qLower in e.id.toLowerAscii(): return true
  if qLower in e.namespace.toLowerAscii(): return true
  if qLower in e.uriTemplate.toLowerAscii(): return true
  if qLower in e.summary.toLowerAscii(): return true
  if qLower in e.description.toLowerAscii(): return true
  for err in e.errors:
    if qLower in ($err.code) or qLower in err.name.toLowerAscii(): return true
  if schemaContainsText(e.inputSchema, qLower): return true
  if schemaContainsText(e.outputSchema, qLower): return true
  false

# --- Constructor & Reducers -----------------------------------------------

proc dialectFromString*(s: string): RpcExampleDialect =
  case s
  of "ts", "typescript": redMcpTs
  of "py", "python": redMcpPy
  of "nim": redNim
  of "curl": redCurlHttp
  else: redWireJsonRpc

proc dialectToString*(d: RpcExampleDialect): string =
  case d
  of redWireJsonRpc: "wire"
  of redMcpTs: "ts"
  of redMcpPy: "py"
  of redNim: "nim"
  of redCurlHttp: "curl"

proc transportLabel*(t: RpcTransportKind): string =
  case t
  of rtStdio: "stdio"
  of rtStreamableHttp: "Streamable HTTP"
  of rtSse: "SSE"
  of rtWebSocket: "WebSocket"

proc newRpcMcpReferenceVM*(ingest: RpcSpecIngest;
                           storageGet: RpcStorageGet = nil;
                           storageSet: RpcStorageSet = nil): RpcMcpReferenceVM =
  let initDialect =
    if not storageGet.isNil: dialectFromString(storageGet(rpcDialectStorageKey))
    else: redWireJsonRpc
  let initTransport =
    if ingest.spec.transports.len > 0: ingest.spec.transports[0] else: rtStdio

  var firstAnchor = ""
  if ingest.spec.entries.len > 0:
    var reg = newAnchorIdRegistry()
    firstAnchor = mintRpcEntryAnchor(reg, ingest.spec.entries[0])

  result = RpcMcpReferenceVM(
    spec: ingest.spec,
    errors: ingest.errors,
    activeNamespace: createSignal(""),
    kindFilter: createSignal(set[RpcEntryKind]({})),
    directionFilter: createSignal(set[RpcDirection]({})),
    searchQuery: createSignal(""),
    activeEntryAnchor: createSignal(firstAnchor),
    expandedSchemaNodes: createSignal(initHashSet[string]()),
    selectedUnionBranches: createSignal(initTable[string, int]()),
    selectedExampleDialect: createSignal(initDialect),
    selectedWirePane: createSignal(rwpRequest),
    selectedTransport: createSignal(initTransport),
    storageGet: storageGet,
    storageSet: storageSet)

  let vm = result
  result.namespaceTree = createMemo(proc(): seq[RpcNamespaceGroup] =
    var reg = newAnchorIdRegistry()
    var order: seq[string] = @[]
    var buckets = initTable[string, seq[tuple[anchorId, name: string, kind: RpcEntryKind, direction: RpcDirection]]]()
    let activeNs = vm.activeNamespace.val
    for e in vm.spec.entries:
      let anchor = mintRpcEntryAnchor(reg, e)
      let ns = if e.namespace.len > 0: e.namespace else: "default"
      if not buckets.hasKey(ns):
        order.add ns
        buckets[ns] = @[]
      buckets[ns].add (anchor, e.name, e.kind, e.direction)
    for ns in order:
      result.add RpcNamespaceGroup(
        name: ns,
        count: buckets[ns].len,
        isActive: activeNs == ns,
        entries: buckets[ns])
  )

  result.visibleEntries = createMemo(proc(): seq[RpcEntryViewModel] =
    var reg = newAnchorIdRegistry()
    let nsFilter = vm.activeNamespace.val
    let kFilter = vm.kindFilter.val
    let dFilter = vm.directionFilter.val
    let qLower = vm.searchQuery.val.strip().toLowerAscii()
    let expanded = vm.expandedSchemaNodes.val
    let branches = vm.selectedUnionBranches.val
    let transport = vm.selectedTransport.val

    for e in vm.spec.entries:
      let anchor = mintRpcEntryAnchor(reg, e)
      let ns = if e.namespace.len > 0: e.namespace else: "default"
      if nsFilter.len > 0 and ns != nsFilter: continue
      if kFilter.card > 0 and e.kind notin kFilter: continue
      if dFilter.card > 0 and e.direction notin dFilter: continue
      if not entryMatchesSearch(e, qLower): continue

      var evm = RpcEntryViewModel(
        anchorId: anchor,
        spec: e,
        hasInputSchema: e.inputSchema != nil,
        hasOutputSchema: e.outputSchema != nil,
        wireRequest: synthesizeWireRequest(e, branches),
        wireResponse: synthesizeWireResponse(e, branches),
        wireError: synthesizeWireError(e),
        sdkExamples: synthesizeSdkExamples(e, transport, branches))
      if e.inputSchema != nil:
        evm.inputTree = resolveSchemaTree(e.inputSchema, expanded, branches, rpcSchemaAnchorPrefix)
      if e.outputSchema != nil:
        evm.outputTree = resolveSchemaTree(e.outputSchema, expanded, branches, rpcSchemaAnchorPrefix)
      for err in e.errors:
        let isStd = err.code in [-32700, -32600, -32601, -32602, -32603]
        evm.entryErrors.add toErrorRow(err, isStd, expanded, branches)
      result.add evm
  )

  result.errorCatalog = createMemo(proc(): seq[RpcErrorRow] =
    buildErrorCatalog(vm.spec, vm.expandedSchemaNodes.val, vm.selectedUnionBranches.val)
  )

proc selectUnionBranch*(vm: RpcMcpReferenceVM; schemaPath: string; branchIdx: int) =
  var next = vm.selectedUnionBranches.val
  next[schemaPath] = branchIdx
  vm.selectedUnionBranches.val = next

proc toggleKindFilter*(vm: RpcMcpReferenceVM; kind: RpcEntryKind) =
  var s = vm.kindFilter.val
  if kind in s: s.excl kind else: s.incl kind
  vm.kindFilter.val = s

proc toggleDirectionFilter*(vm: RpcMcpReferenceVM; dir: RpcDirection) =
  var s = vm.directionFilter.val
  if dir in s: s.excl dir else: s.incl dir
  vm.directionFilter.val = s

proc setExampleDialect*(vm: RpcMcpReferenceVM; dialect: RpcExampleDialect) =
  vm.selectedExampleDialect.val = dialect
  if not vm.storageSet.isNil:
    vm.storageSet(rpcDialectStorageKey, dialectToString(dialect))

proc expandAllForEntry*(vm: RpcMcpReferenceVM; entry: RpcEntrySpec) =
  var next = vm.expandedSchemaNodes.val
  collectAllSchemaPaths(entry.inputSchema, next)
  collectAllSchemaPaths(entry.outputSchema, next)
  vm.expandedSchemaNodes.val = next

proc collapseAllForEntry*(vm: RpcMcpReferenceVM; entry: RpcEntrySpec) =
  var toRemove = initHashSet[string]()
  collectAllSchemaPaths(entry.inputSchema, toRemove)
  collectAllSchemaPaths(entry.outputSchema, toRemove)
  var next = initHashSet[string]()
  for p in vm.expandedSchemaNodes.val:
    if p notin toRemove: next.incl p
  vm.expandedSchemaNodes.val = next
