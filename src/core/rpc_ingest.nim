## isonim-docs Layer 3 — Protocol Ingestion for JSON-RPC 2.0, Anthropic MCP,
## Debug Adapter Protocol (DAP), and OpenRPC 1.3 (`rpc_ingest.nim`).
##
## Pure, filesystem-free, dual-target (`nim c` & `nim js`), using `spec_node`
## (typed JSON/YAML parser) and `json_schema_ir`. Tolerant by contract: never
## raises on malformed input.

import std/[strutils, tables, sets]
import ./spec_node
import ./json_schema_ir
export json_schema_ir

type
  RpcProtocolKind* = enum
    rpkJsonRpc2
    rpkMcp
    rpkDap
    rpkOpenRpc

  RpcEntryKind* = enum
    rekMethod
    rekTool
    rekResource
    rekPrompt
    rekNotification
    rekEvent

  RpcDirection* = enum
    rdClientToServer
    rdServerToClient
    rdBidirectional

  RpcTransportKind* = enum
    rtStdio
    rtStreamableHttp
    rtSse
    rtWebSocket

  McpToolAnnotations* = object
    present*: bool
    readOnlyHint*: bool
    destructiveHint*: bool
    idempotentHint*: bool
    openWorldHint*: bool
    requiresHumanApproval*: bool

  RpcErrorSpec* = object
    code*: int                     ## e.g. -32602, -32001
    name*: string                  ## e.g. "InvalidParams"
    summary*: string
    description*: string
    retryable*: bool
    dataSchema*: JsonSchemaNode    ## optional structured error.data schema

  RpcEntrySpec* = object
    id*: string                    ## canonical method/tool/resource identifier
    namespace*: string             ## capability/tag namespace (e.g. "tools", "debug")
    name*: string                  ## wire method name or tool/prompt name
    uriTemplate*: string           ## populated for rekResource (e.g. "trace://{id}/frames")
    mimeType*: string              ## populated for rekResource
    kind*: RpcEntryKind
    direction*: RpcDirection
    summary*: string
    description*: string
    deprecated*: bool
    deprecatedMsg*: string
    requiredCapabilities*: seq[string] ## e.g. @["tools.listChanged", "supportsStepBack"]
    paramStructure*: string        ## "by-name" | "by-position" | "either"
    inputSchema*: JsonSchemaNode   ## params / tool inputSchema / prompt arguments
    outputSchema*: JsonSchemaNode  ## result / tool outputSchema (nil for notifications/events)
    annotations*: McpToolAnnotations
    errors*: seq[RpcErrorSpec]     ## method-specific errors
    examples*: seq[tuple[title: string, requestJson: string, responseJson: string]]

  RpcReferenceSpec* = object
    title*: string
    version*: string
    protocol*: RpcProtocolKind
    description*: string
    transports*: seq[RpcTransportKind]
    authSummary*: string           ## e.g. OAuth 2.1 + RFC 8707 resource indicators
    entries*: seq[RpcEntrySpec]
    globalErrors*: seq[RpcErrorSpec]
    components*: seq[tuple[name: string, schema: JsonSchemaNode]]

  RpcSpecIngest* = object
    ok*: bool
    spec*: RpcReferenceSpec
    errors*: seq[string]

proc parseTransport(s: string): RpcTransportKind =
  case s.toLowerAscii().replace("_", "-")
  of "streamable-http", "http", "https": rtStreamableHttp
  of "sse", "http-sse": rtSse
  of "websocket", "ws", "wss": rtWebSocket
  else: rtStdio

proc parseDirection(s: string; defaultVal = rdClientToServer): RpcDirection =
  case s.toLowerAscii().replace("_", "-")
  of "server-to-client", "s2c", "server->client": rdServerToClient
  of "bidirectional", "both": rdBidirectional
  of "client-to-server", "c2s", "client->server": rdClientToServer
  else: defaultVal

proc parseEntryKind(s: string; defaultVal = rekMethod): RpcEntryKind =
  case s.toLowerAscii()
  of "tool": rekTool
  of "resource", "resourcetemplate": rekResource
  of "prompt": rekPrompt
  of "notification": rekNotification
  of "event": rekEvent
  else: defaultVal

proc parseStrList(n: SpecNode): seq[string] =
  if n == nil: return @[]
  if n.kind == snkSeq:
    for it in n.items:
      let s = scalarStr(it)
      if s.len > 0: result.add s
  elif n.isScalar:
    let s = scalarStr(n)
    if s.len > 0: result.add s

proc parseTransports(n: SpecNode; fallback: seq[RpcTransportKind]): seq[RpcTransportKind] =
  if n != nil and n.kind == snkSeq:
    for it in n.items:
      let s = if it.kind == snkMap: fieldStr(it, "type") else: scalarStr(it)
      if s.len > 0:
        let t = parseTransport(s)
        if t notin result: result.add t
  if result.len == 0:
    result = fallback

proc parseErrorList(n: SpecNode; comps: Table[string, SpecNode]; pathPrefix: string): seq[RpcErrorSpec] =
  if n == nil or n.kind != snkSeq: return @[]
  for idx, item in n.items:
    if item == nil or item.kind != snkMap: continue
    let code = fieldInt(item, "code", -32000)
    let dataNode = getField(item, "dataSchema")
    let rawData = if dataNode != nil: dataNode else: getField(item, "data")
    result.add RpcErrorSpec(
      code: code,
      name: fieldStr(item, "name"),
      summary: fieldStr(item, "summary") & (if fieldStr(item, "summary").len == 0: fieldStr(item, "message") else: ""),
      description: fieldStr(item, "description"),
      retryable: fieldBool(item, "retryable", false),
      dataSchema: (if rawData != nil and rawData.kind == snkMap:
                     buildJsonSchemaNode(rawData, comps, initHashSet[string](),
                       pathPrefix & ".err" & $idx)
                   else: nil))

proc parseAnnotations(n: SpecNode): McpToolAnnotations =
  if n == nil or n.kind != snkMap: return
  result.present = true
  result.readOnlyHint = fieldBool(n, "readOnlyHint", fieldBool(n, "readOnly", false))
  result.destructiveHint = fieldBool(n, "destructiveHint", fieldBool(n, "destructive", false))
  result.idempotentHint = fieldBool(n, "idempotentHint", fieldBool(n, "idempotent", false))
  result.openWorldHint = fieldBool(n, "openWorldHint", fieldBool(n, "openWorld", false))
  result.requiresHumanApproval = fieldBool(n, "requiresHumanApproval", fieldBool(n, "hitl", false))

proc collectComponents(root: SpecNode): Table[string, SpecNode] =
  result = initTable[string, SpecNode]()
  let comps = getField(root, "components")
  let schemas = getField(comps, "schemas")
  if schemas != nil and schemas.kind == snkMap:
    for f in schemas.fields: result[f.key] = f.val
  let defs = getField(root, "definitions")
  if defs != nil and defs.kind == snkMap:
    for f in defs.fields:
      if not result.hasKey(f.key): result[f.key] = f.val
  let ddefs = getField(root, "$defs")
  if ddefs != nil and ddefs.kind == snkMap:
    for f in ddefs.fields:
      if not result.hasKey(f.key): result[f.key] = f.val

proc populateComponentSpecs(spec: var RpcReferenceSpec; comps: Table[string, SpecNode]) =
  for name, rawSchema in comps:
    spec.components.add (name, buildJsonSchemaNode(rawSchema, comps, initHashSet[string](), "comp." & name))

# --- 1. OpenRPC 1.3 ingestion ---------------------------------------------

proc ingestOpenRpc(root: SpecNode): RpcReferenceSpec =
  let comps = collectComponents(root)
  result.protocol = rpkOpenRpc
  let info = getField(root, "info")
  result.title = fieldStr(info, "title")
  if result.title.len == 0: result.title = "OpenRPC Reference"
  result.version = fieldStr(info, "version")
  result.description = fieldStr(info, "description")
  result.transports = parseTransports(getField(root, "transports"), @[rtStreamableHttp, rtWebSocket])
  result.authSummary = fieldStr(root, "auth")
  populateComponentSpecs(result, comps)

  let compErrors = getField(getField(root, "components"), "errors")
  if compErrors != nil and compErrors.kind == snkMap:
    var idx = 0
    for f in compErrors.fields:
      let name = f.key
      let errNode = f.val
      if errNode.kind != snkMap: continue
      result.globalErrors.add RpcErrorSpec(
        code: fieldInt(errNode, "code", -32000),
        name: (if fieldStr(errNode, "name").len > 0: fieldStr(errNode, "name") else: name),
        summary: fieldStr(errNode, "message"),
        description: fieldStr(errNode, "description"),
        retryable: fieldBool(errNode, "retryable", false),
        dataSchema: (if getField(errNode, "data") != nil:
                       buildJsonSchemaNode(getField(errNode, "data"), comps, initHashSet[string](), "gerr." & $idx)
                     else: nil))
      inc idx

  let methods = getField(root, "methods")
  if methods != nil and methods.kind == snkSeq:
    for m in methods.items:
      if m == nil or m.kind != snkMap: continue
      let mName = fieldStr(m, "name")
      var ns = "methods"
      let tags = getField(m, "tags")
      if tags != nil and tags.kind == snkSeq and tags.items.len > 0:
        let t0 = tags.items[0]
        let tName = if t0.kind == snkMap: fieldStr(t0, "name") else: scalarStr(t0)
        if tName.len > 0: ns = tName
      elif '/' in mName:
        ns = mName.split('/')[0]
      elif '.' in mName:
        ns = mName.split('.')[0]

      let ps = fieldStr(m, "paramStructure")
      let paramStruct = if ps.len > 0: ps else: "either"

      # Convert OpenRPC ContentDescriptor params array -> object JsonSchemaNode.
      var inputNode = newSchemaNode(mName & ".params", skObject)
      inputNode.title = "Parameters"
      let paramsArr = getField(m, "params")
      if paramsArr != nil and paramsArr.kind == snkSeq:
        for p in paramsArr.items:
          if p == nil or p.kind != snkMap: continue
          let pName = fieldStr(p, "name")
          let pSchema = buildJsonSchemaNode(getField(p, "schema"), comps,
            initHashSet[string](), mName & ".params." & pName)
          let pDesc = if fieldStr(p, "description").len > 0: fieldStr(p, "description")
                      else: fieldStr(p, "summary")
          inputNode.properties.add SchemaProperty(
            name: pName,
            required: fieldBool(p, "required", false),
            deprecated: fieldBool(p, "deprecated", false),
            description: pDesc,
            schema: pSchema)

      var outputNode: JsonSchemaNode = nil
      let resNode = getField(m, "result")
      if resNode != nil and resNode.kind == snkMap:
        outputNode = buildJsonSchemaNode(getField(resNode, "schema"), comps,
          initHashSet[string](), mName & ".result")
        if outputNode.title.len == 0:
          outputNode.title = fieldStr(resNode, "name")
        if outputNode.description.len == 0:
          outputNode.description = fieldStr(resNode, "description")

      var examples: seq[tuple[title: string, requestJson: string, responseJson: string]] = @[]
      let exArr = getField(m, "examples")
      if exArr != nil and exArr.kind == snkSeq:
        for ex in exArr.items:
          if ex == nil or ex.kind != snkMap: continue
          let exTitle = fieldStr(ex, "name")
          var reqJson = ""
          let exParams = getField(ex, "params")
          if exParams != nil and exParams.kind == snkSeq:
            if paramStruct == "by-position":
              var vals: seq[string] = @[]
              for ep in exParams.items:
                vals.add toJsonLiteral(getField(ep, "value"))
              reqJson = "[" & vals.join(", ") & "]"
            else:
              var kv: seq[string] = @[]
              for ep in exParams.items:
                kv.add escapeJsonLit(fieldStr(ep, "name")) & ": " & toJsonLiteral(getField(ep, "value"))
              reqJson = "{ " & kv.join(", ") & " }"
          var respJson = ""
          let exRes = getField(ex, "result")
          if exRes != nil and exRes.kind == snkMap:
            respJson = toJsonLiteral(getField(exRes, "value"))
          examples.add (exTitle, reqJson, respJson)

      let isNotif = outputNode == nil and fieldBool(m, "notification", false)
      result.entries.add RpcEntrySpec(
        id: mName,
        namespace: ns,
        name: mName,
        kind: (if isNotif: rekNotification else: rekMethod),
        direction: parseDirection(fieldStr(m, "direction"), rdClientToServer),
        summary: fieldStr(m, "summary"),
        description: fieldStr(m, "description"),
        deprecated: fieldBool(m, "deprecated", false),
        deprecatedMsg: fieldStr(m, "deprecatedMsg"),
        requiredCapabilities: parseStrList(getField(m, "requiredCapabilities")),
        paramStructure: paramStruct,
        inputSchema: inputNode,
        outputSchema: outputNode,
        errors: parseErrorList(getField(m, "errors"), comps, mName),
        examples: examples)

# --- 2. MCP Manifest ingestion --------------------------------------------

proc ingestMcpManifest(root: SpecNode): RpcReferenceSpec =
  let comps = collectComponents(root)
  result.protocol = rpkMcp
  let info = getField(root, "serverInfo")
  result.title = fieldStr(root, "title")
  if result.title.len == 0: result.title = fieldStr(info, "name")
  if result.title.len == 0: result.title = "MCP Server Reference"
  result.version = fieldStr(root, "version")
  if result.version.len == 0: result.version = fieldStr(info, "version")
  if result.version.len == 0: result.version = fieldStr(root, "mcpVersion")
  result.description = fieldStr(root, "description")
  result.transports = parseTransports(getField(root, "transports"), @[rtStdio, rtStreamableHttp])
  let authNode = getField(root, "auth")
  if authNode != nil:
    if authNode.isScalar: result.authSummary = scalarStr(authNode)
    elif authNode.kind == snkMap:
      result.authSummary = fieldStr(authNode, "summary")
      if result.authSummary.len == 0:
        result.authSummary = fieldStr(authNode, "scheme") & " " & fieldStr(authNode, "description")
  result.globalErrors = parseErrorList(getField(root, "errors"), comps, "global")
  populateComponentSpecs(result, comps)

  # Tools
  let tools = getField(root, "tools")
  if tools != nil and tools.kind == snkSeq:
    for t in tools.items:
      if t == nil or t.kind != snkMap: continue
      let tName = fieldStr(t, "name")
      let ns = if fieldStr(t, "namespace").len > 0: fieldStr(t, "namespace") else: "tools"
      let inNode = buildJsonSchemaNode(getField(t, "inputSchema"), comps,
        initHashSet[string](), tName & ".input")
      let rawOut = getField(t, "outputSchema")
      let outNode = if rawOut != nil: buildJsonSchemaNode(rawOut, comps,
        initHashSet[string](), tName & ".output") else: nil
      result.entries.add RpcEntrySpec(
        id: "tools/" & tName,
        namespace: ns,
        name: tName,
        kind: rekTool,
        direction: rdClientToServer,
        summary: fieldStr(t, "title") & (if fieldStr(t, "title").len == 0: fieldStr(t, "summary") else: ""),
        description: fieldStr(t, "description"),
        deprecated: fieldBool(t, "deprecated", false),
        requiredCapabilities: parseStrList(getField(t, "requiredCapabilities")),
        paramStructure: "by-name",
        inputSchema: inNode,
        outputSchema: outNode,
        annotations: parseAnnotations(getField(t, "annotations")),
        errors: parseErrorList(getField(t, "errors"), comps, tName))

  # Resources & Resource Templates
  for resKey in ["resources", "resourceTemplates"]:
    let resArr = getField(root, resKey)
    if resArr != nil and resArr.kind == snkSeq:
      for r in resArr.items:
        if r == nil or r.kind != snkMap: continue
        let rName = fieldStr(r, "name")
        let uriT = if fieldStr(r, "uriTemplate").len > 0: fieldStr(r, "uriTemplate")
                   else: fieldStr(r, "uri")
        let rawOut = getField(r, "outputSchema")
        let outNode = if rawOut != nil: buildJsonSchemaNode(rawOut, comps,
          initHashSet[string](), rName & ".output") else: nil
        result.entries.add RpcEntrySpec(
          id: "resources/" & (if rName.len > 0: rName else: uriT),
          namespace: (if fieldStr(r, "namespace").len > 0: fieldStr(r, "namespace") else: "resources"),
          name: (if rName.len > 0: rName else: uriT),
          uriTemplate: uriT,
          mimeType: fieldStr(r, "mimeType"),
          kind: rekResource,
          direction: rdClientToServer,
          summary: fieldStr(r, "title"),
          description: fieldStr(r, "description"),
          deprecated: fieldBool(r, "deprecated", false),
          requiredCapabilities: parseStrList(getField(r, "requiredCapabilities")),
          paramStructure: "by-name",
          outputSchema: outNode,
          annotations: McpToolAnnotations(present: true, readOnlyHint: true))

  # Prompts
  let prompts = getField(root, "prompts")
  if prompts != nil and prompts.kind == snkSeq:
    for p in prompts.items:
      if p == nil or p.kind != snkMap: continue
      let pName = fieldStr(p, "name")
      var argSchema = newSchemaNode(pName & ".arguments", skObject)
      argSchema.title = "Prompt Arguments"
      let args = getField(p, "arguments")
      if args != nil and args.kind == snkSeq:
        for a in args.items:
          if a == nil or a.kind != snkMap: continue
          let aName = fieldStr(a, "name")
          argSchema.properties.add SchemaProperty(
            name: aName,
            required: fieldBool(a, "required", false),
            description: fieldStr(a, "description"),
            schema: newSchemaNode(pName & ".arguments." & aName, skString))
      result.entries.add RpcEntrySpec(
        id: "prompts/" & pName,
        namespace: (if fieldStr(p, "namespace").len > 0: fieldStr(p, "namespace") else: "prompts"),
        name: pName,
        kind: rekPrompt,
        direction: rdClientToServer,
        summary: fieldStr(p, "title"),
        description: fieldStr(p, "description"),
        requiredCapabilities: parseStrList(getField(p, "requiredCapabilities")),
        paramStructure: "by-name",
        inputSchema: argSchema)

  # Notifications
  let notifs = getField(root, "notifications")
  if notifs != nil and notifs.kind == snkSeq:
    for n in notifs.items:
      if n == nil or n.kind != snkMap: continue
      let nName = fieldStr(n, "name")
      let methodName = if fieldStr(n, "method").len > 0: fieldStr(n, "method") else: nName
      let rawIn = getField(n, "paramsSchema")
      let inNode = if rawIn != nil: buildJsonSchemaNode(rawIn, comps, initHashSet[string](), methodName & ".params")
                   elif getField(n, "inputSchema") != nil: buildJsonSchemaNode(getField(n, "inputSchema"), comps, initHashSet[string](), methodName & ".params")
                   else: nil
      result.entries.add RpcEntrySpec(
        id: methodName,
        namespace: (if fieldStr(n, "namespace").len > 0: fieldStr(n, "namespace") else: "notifications"),
        name: methodName,
        kind: rekNotification,
        direction: parseDirection(fieldStr(n, "direction"), rdServerToClient),
        summary: fieldStr(n, "summary"),
        description: fieldStr(n, "description"),
        requiredCapabilities: parseStrList(getField(n, "requiredCapabilities")),
        paramStructure: "by-name",
        inputSchema: inNode,
        outputSchema: nil)

# --- 3. DAP JSON Schema ingestion -----------------------------------------

proc dapAllOfBaseRef(defNode: SpecNode): string =
  let allOf = getField(defNode, "allOf")
  if allOf == nil or allOf.kind != snkSeq: return ""
  for item in allOf.items:
    let r = fieldStr(item, "$ref")
    if r.len > 0:
      let sl = r.rfind('/')
      return if sl >= 0: r[sl + 1 .. ^1] else: r
  ""

proc ingestDapSchema(root: SpecNode): RpcReferenceSpec =
  let comps = collectComponents(root)
  result.protocol = rpkDap
  result.title = if fieldStr(root, "title").len > 0: fieldStr(root, "title") else: "Debug Adapter Protocol"
  result.version = fieldStr(root, "version")
  result.description = fieldStr(root, "description")
  result.transports = @[rtStdio, rtWebSocket]
  populateComponentSpecs(result, comps)

  let defs = getField(root, "definitions")
  if defs == nil or defs.kind != snkMap: return
  for f in defs.fields:
    let base = dapAllOfBaseRef(f.val)
    if base in ["Request", "ReverseRequest", "Event"]:
      let built = buildJsonSchemaNode(f.val, comps, initHashSet[string](), f.key)
      var wireName = f.key
      var argsSchema: JsonSchemaNode = nil
      for p in built.properties:
        if p.name in ["command", "event"] and p.schema != nil:
          if p.schema.constraints.constVal.len > 0:
            wireName = p.schema.constraints.constVal.strip(chars = {'"'})
          elif p.schema.constraints.enumValues.len == 1:
            wireName = p.schema.constraints.enumValues[0].strip(chars = {'"'})
        elif p.name in ["arguments", "body"]:
          argsSchema = p.schema

      var outSchema: JsonSchemaNode = nil
      if base in ["Request", "ReverseRequest"]:
        let respKey = f.key.replace("Request", "Response")
        if comps.hasKey(respKey):
          let builtResp = buildJsonSchemaNode(comps[respKey], comps, initHashSet[string](), respKey)
          for p in builtResp.properties:
            if p.name == "body":
              outSchema = p.schema
              break
          if outSchema == nil:
            outSchema = builtResp

      let kind = if base == "Event": rekEvent else: rekMethod
      let dir = if base == "Request": rdClientToServer else: rdServerToClient
      result.entries.add RpcEntrySpec(
        id: wireName,
        namespace: (if base == "Event": "events" else: "requests"),
        name: wireName,
        kind: kind,
        direction: dir,
        summary: fieldStr(f.val, "description"),
        description: built.description,
        paramStructure: "by-name",
        inputSchema: argsSchema,
        outputSchema: outSchema)

# --- 4. Generic JSON-RPC 2.0 Catalog (`jsonrpc-ref/1`) --------------------

proc ingestJsonRpcCatalog(root: SpecNode): RpcReferenceSpec =
  let comps = collectComponents(root)
  result.protocol = rpkJsonRpc2
  result.title = if fieldStr(root, "title").len > 0: fieldStr(root, "title") else: "JSON-RPC 2.0 Reference"
  result.version = fieldStr(root, "version")
  result.description = fieldStr(root, "description")
  result.transports = parseTransports(getField(root, "transports"), @[rtStreamableHttp, rtWebSocket])
  result.authSummary = fieldStr(root, "authSummary")
  result.globalErrors = parseErrorList(getField(root, "errors"), comps, "global")
  populateComponentSpecs(result, comps)

  let entriesNode =
    if getField(root, "entries") != nil: getField(root, "entries")
    else: getField(root, "methods")
  if entriesNode != nil and entriesNode.kind == snkSeq:
    for e in entriesNode.items:
      if e == nil or e.kind != snkMap: continue
      let eName = fieldStr(e, "name")
      let ns = if fieldStr(e, "namespace").len > 0: fieldStr(e, "namespace")
               elif '/' in eName: eName.split('/')[0]
               elif '.' in eName: eName.split('.')[0]
               else: "rpc"
      let rawIn = if getField(e, "inputSchema") != nil: getField(e, "inputSchema") else: getField(e, "params")
      let rawOut = if getField(e, "outputSchema") != nil: getField(e, "outputSchema") else: getField(e, "result")
      let kind = parseEntryKind(fieldStr(e, "kind"), rekMethod)
      result.entries.add RpcEntrySpec(
        id: (if fieldStr(e, "id").len > 0: fieldStr(e, "id") else: eName),
        namespace: ns,
        name: eName,
        uriTemplate: fieldStr(e, "uriTemplate"),
        mimeType: fieldStr(e, "mimeType"),
        kind: kind,
        direction: parseDirection(fieldStr(e, "direction"), rdClientToServer),
        summary: fieldStr(e, "summary"),
        description: fieldStr(e, "description"),
        deprecated: fieldBool(e, "deprecated", false),
        deprecatedMsg: fieldStr(e, "deprecatedMsg"),
        requiredCapabilities: parseStrList(getField(e, "requiredCapabilities")),
        paramStructure: (if fieldStr(e, "paramStructure").len > 0: fieldStr(e, "paramStructure") else: "by-name"),
        inputSchema: (if rawIn != nil: buildJsonSchemaNode(rawIn, comps, initHashSet[string](), eName & ".params") else: nil),
        outputSchema: (if rawOut != nil and kind notin {rekNotification, rekEvent}:
                         buildJsonSchemaNode(rawOut, comps, initHashSet[string](), eName & ".result")
                       else: nil),
        annotations: parseAnnotations(getField(e, "annotations")),
        errors: parseErrorList(getField(e, "errors"), comps, eName))

# --- Public tolerant entry point ------------------------------------------

proc ingestRpcSpec*(raw: string; sourcePath: string = ""): RpcSpecIngest =
  if raw.strip().len == 0:
    return RpcSpecIngest(ok: false, errors: @["empty RPC/MCP specification"])
  var root: SpecNode
  try:
    root = parseSpecDocument(raw, sourcePath)
  except CatchableError as e:
    return RpcSpecIngest(ok: false, errors: @["failed to parse RPC/MCP spec: " & e.msg])
  except:
    return RpcSpecIngest(ok: false, errors: @["failed to parse RPC/MCP spec: " & getCurrentExceptionMsg()])

  if root == nil or root.kind != snkMap:
    return RpcSpecIngest(ok: false, errors: @["RPC/MCP spec root must be an object/mapping"])

  try:
    if hasField(root, "openrpc"):
      result.spec = ingestOpenRpc(root)
      result.ok = true
    elif fieldStr(root, "schema") == "jsonrpc-ref/1":
      result.spec = ingestJsonRpcCatalog(root)
      result.ok = true
    elif hasField(root, "mcpVersion") or hasField(root, "tools") or
         hasField(root, "resources") or hasField(root, "resourceTemplates") or
         hasField(root, "prompts"):
      result.spec = ingestMcpManifest(root)
      result.ok = true
    elif hasField(root, "$schema") and hasField(root, "definitions") and
         (hasField(getField(root, "definitions"), "Request") or
          hasField(getField(root, "definitions"), "ProtocolMessage") or
          hasField(getField(root, "definitions"), "Event")):
      result.spec = ingestDapSchema(root)
      result.ok = true
    elif hasField(root, "methods") or hasField(root, "entries"):
      result.spec = ingestJsonRpcCatalog(root)
      result.ok = true
    else:
      return RpcSpecIngest(ok: false,
        errors: @["unrecognized protocol schema: expected OpenRPC 1.3, MCP manifest, DAP schema, or jsonrpc-ref/1"])
  except CatchableError as e:
    return RpcSpecIngest(ok: false, errors: @["failed to build RPC/MCP model: " & e.msg])
  except:
    return RpcSpecIngest(ok: false, errors: @["failed to build RPC/MCP model: " & getCurrentExceptionMsg()])
