## isonim-docs Layer 3 — OpenAPI v3.0 / v3.1 / v3.2 ingestion (M7 + SOTA upgrade).
##
## Pure, filesystem-free, dual-target (`nim c` & `nim js`) ingestion over the
## shared typed `SpecNode` YAML/JSON parser (`core/spec_node.nim`) and shared
## `JsonSchemaNode` IR (`core/json_schema_ir.nim`).
##
## Preserves 100% backward compatibility with M7 `OpenApiSchema`,
## `OpenApiRequestBody`, `OpenApiResponse`, `OpenApiOperation`, `OpenApiSpec`,
## `OpenApiIngest`, and `ingestOpenApi`, while adding full OAS 3.1/3.2
## constructs (`oneOf`/`anyOf`/`allOf` + `discriminator`, 3.1 nullable type
## arrays, `securitySchemes` + scopes, multi-media-type bodies/responses,
## response headers, `text/event-stream` SSE `itemSchema`, and Try-It types).

import std/[strutils, tables, sets]
import ./spec_node
import ./json_schema_ir
import ./url_safety

export spec_node, json_schema_ir

type
  OpenApiTag* = object
    name*: string
    description*: string
    externalDocsUrl*: string       ## validated against http:/https: allowlist

  OpenApiSecurityKind* = enum
    oskHttp                        ## Bearer JWT / Basic
    oskApiKey                      ## header / query / cookie
    oskOAuth2
    oskOpenIdConnect

  OpenApiSecurityScheme* = object
    name*: string
    kind*: OpenApiSecurityKind
    scheme*: string                ## e.g. "bearer", "basic"
    bearerFormat*: string          ## e.g. "JWT"
    paramName*: string             ## header/query/cookie name for apiKey
    location*: string              ## "header" | "query" | "cookie"
    description*: string
    scopes*: seq[tuple[name: string, description: string]]

  OpenApiSecurityReq* = object
    ## A single OR-alternative security requirement (all entries within `schemes` are ANDed).
    schemes*: seq[tuple[schemeName: string, scopes: seq[string]]]

  OpenApiSseEvent* = object
    eventName*: string             ## SSE `event:` discriminator (or "message")
    summary*: string
    retryMs*: int                  ## optional `retry:` hint (-1 if unset)
    dataSchema*: JsonSchemaNode
    exampleJson*: string

  OpenApiMediaType* = object
    contentType*: string           ## application/json, multipart/form-data, text/event-stream
    schemaNode*: JsonSchemaNode
    exampleJson*: string
    sseEvents*: seq[OpenApiSseEvent]

  OpenApiHeaderSpec* = object
    name*: string                  ## e.g. "Retry-After", "X-Request-Id"
    description*: string
    required*: bool
    schemaNode*: JsonSchemaNode

  ApiTryItRequest* = object
    httpMethod*: string
    serverBaseUrl*: string         ## MUST match one of spec.servers (no arbitrary target origins)
    path*: string
    pathParams*: seq[tuple[name, val: string]]
    queryParams*: seq[tuple[name, val: string]]
    headers*: seq[tuple[name, val: string]]
    authHeaderName*: string
    authToken*: string             ## memory-only; never persisted or echoed into default snippets
    contentType*: string
    body*: string

  ApiTryItResponse* = object
    ok*: bool
    status*: int
    statusText*: string
    headers*: seq[tuple[name, val: string]]
    body*: string
    durationMs*: int
    errorMessage*: string          ## CORS / network / timeout error message

  ApiTryItState* = object
    draft*: ApiTryItRequest
    inFlight*: bool
    requestSeq*: int               ## monotonic counter to drop stale out-of-order responses
    cancelled*: bool
    revealSecretsInSnippet*: bool  ## default false (masks authToken as $API_TOKEN)
    hasResponse*: bool
    lastResponse*: ApiTryItResponse
    forbiddenHeaderWarnings*: seq[string]

  ApiHttpExecutor* = proc(
    req: ApiTryItRequest;
    onResult: proc(res: ApiTryItResponse) {.closure.}
  ) {.closure.}

  # --- Backward-compatible M7 types (retained alongside JsonSchemaNode) ---

  OpenApiSchema* = ref object
    typ*: string
    format*: string
    description*: string
    refName*: string
    properties*: seq[OpenApiProperty]
    required*: seq[string]
    items*: OpenApiSchema
    enumValues*: seq[string]

  OpenApiProperty* = object
    name*: string
    schema*: OpenApiSchema

  OpenApiParameter* = object
    name*: string
    location*: string
    description*: string
    required*: bool
    deprecated*: bool
    schema*: OpenApiSchema
    schemaNode*: JsonSchemaNode

  OpenApiRequestBody* = object
    present*: bool
    description*: string
    required*: bool
    contentType*: string
    schema*: OpenApiSchema
    schemaNode*: JsonSchemaNode

  OpenApiResponse* = object
    statusCode*: string
    description*: string
    contentType*: string
    schema*: OpenApiSchema
    mediaTypes*: seq[OpenApiMediaType]
    headers*: seq[OpenApiHeaderSpec]

  OpenApiOperation* = object
    httpMethod*: string
    path*: string
    operationId*: string
    summary*: string
    description*: string
    tags*: seq[string]
    deprecated*: bool
    deprecatedReason*: string
    rateLimitNotes*: string
    securityExplicit*: bool
    security*: seq[OpenApiSecurityReq]
    parameters*: seq[OpenApiParameter]
    requestBody*: OpenApiRequestBody
    requestMediaTypes*: seq[OpenApiMediaType]
    responses*: seq[OpenApiResponse]

  OpenApiSpec* = object
    openapiVersion*: string
    title*: string
    version*: string
    description*: string
    servers*: seq[string]
    tags*: seq[OpenApiTag]
    securitySchemes*: seq[OpenApiSecurityScheme]
    defaultSecurity*: seq[OpenApiSecurityReq]
    operations*: seq[OpenApiOperation]
    schemas*: seq[OpenApiProperty]
    schemaNodes*: seq[tuple[name: string, schema: JsonSchemaNode]]

  OpenApiIngest* = object
    ok*: bool
    spec*: OpenApiSpec
    errors*: seq[string]

const httpMethods = ["get", "put", "post", "delete", "patch", "options", "head", "trace"]

# --- Legacy OpenApiSchema builder (kept 100% faithful for M7 compat) ------

proc buildLegacySchema(node: SpecNode; components: Table[string, SpecNode];
                       resolving: HashSet[string]): OpenApiSchema =
  if node == nil:
    return OpenApiSchema()
  if node.kind != snkMap:
    return OpenApiSchema(typ: scalarStr(node))

  let refNode = getField(node, "$ref")
  if refNode != nil and refNode.kind == snkString:
    let refStr = refNode.strVal
    let slash = refStr.rfind('/')
    let name = if slash >= 0: refStr[slash + 1 .. ^1] else: refStr
    if name in resolving:
      return OpenApiSchema(refName: name, typ: "object")
    if components.hasKey(name):
      var nextResolving = resolving
      nextResolving.incl name
      result = buildLegacySchema(components[name], components, nextResolving)
      result.refName = name
      return result
    return OpenApiSchema(refName: name)

  var typStr = fieldStr(node, "type")
  let typeNode = getField(node, "type")
  if typeNode != nil and typeNode.kind == snkSeq:
    for it in typeNode.items:
      let s = scalarStr(it)
      if s != "null" and s.len > 0:
        typStr = s
        break

  result = OpenApiSchema(
    typ: typStr,
    format: fieldStr(node, "format"),
    description: fieldStr(node, "description"))

  let props = getField(node, "properties")
  if props != nil and props.kind == snkMap:
    if result.typ.len == 0: result.typ = "object"
    for f in props.fields:
      result.properties.add OpenApiProperty(
        name: f.key, schema: buildLegacySchema(f.val, components, resolving))

  let req = getField(node, "required")
  if req != nil and req.kind == snkSeq:
    for it in req.items:
      if it.isScalar: result.required.add scalarStr(it)

  let items = getField(node, "items")
  if items != nil:
    if result.typ.len == 0: result.typ = "array"
    result.items = buildLegacySchema(items, components, resolving)

  let enumNode = getField(node, "enum")
  if enumNode != nil and enumNode.kind == snkSeq:
    for it in enumNode.items:
      if it.isScalar: result.enumValues.add scalarStr(it)

# --- OpenAPI 3.1/3.2 helpers ----------------------------------------------

proc parseSecurityReqs(node: SpecNode): seq[OpenApiSecurityReq] =
  if node == nil or node.kind != snkSeq: return @[]
  for item in node.items:
    if item == nil or item.kind != snkMap: continue
    var req = OpenApiSecurityReq()
    for f in item.fields:
      var scopes: seq[string] = @[]
      if f.val != nil and f.val.kind == snkSeq:
        for sc in f.val.items:
          let s = scalarStr(sc)
          if s.len > 0: scopes.add s
      req.schemes.add (f.key, scopes)
    result.add req

proc parseSecuritySchemes(comps: SpecNode): seq[OpenApiSecurityScheme] =
  let ssNode = getField(comps, "securitySchemes")
  if ssNode == nil or ssNode.kind != snkMap: return @[]
  for f in ssNode.fields:
    if f.val == nil or f.val.kind != snkMap: continue
    let t = fieldStr(f.val, "type").toLowerAscii()
    let kind = case t
      of "apikey": oskApiKey
      of "oauth2": oskOAuth2
      of "openidconnect": oskOpenIdConnect
      else: oskHttp
    var scopes: seq[tuple[name, description: string]] = @[]
    let flows = getField(f.val, "flows")
    if flows != nil and flows.kind == snkMap:
      for flowEntry in flows.fields:
        let scNode = getField(flowEntry.val, "scopes")
        if scNode != nil and scNode.kind == snkMap:
          for sf in scNode.fields:
            scopes.add (sf.key, scalarStr(sf.val))
    result.add OpenApiSecurityScheme(
      name: f.key,
      kind: kind,
      scheme: fieldStr(f.val, "scheme"),
      bearerFormat: fieldStr(f.val, "bearerFormat"),
      paramName: fieldStr(f.val, "name"),
      location: fieldStr(f.val, "in"),
      description: fieldStr(f.val, "description"),
      scopes: scopes)

proc parseSseEvents(mediaVal: SpecNode; components: Table[string, SpecNode];
                    pathPrefix: string): seq[OpenApiSseEvent] =
  # Support explicit `x-sse-events` list OR OpenAPI 3.2 `itemSchema` (including oneOf variants).
  let customEvents = getField(mediaVal, "x-sse-events")
  if customEvents != nil and customEvents.kind == snkSeq:
    for idx, ev in customEvents.items:
      if ev == nil or ev.kind != snkMap: continue
      let dataNode = buildJsonSchemaNode(getField(ev, "schema"), components,
        initHashSet[string](), pathPrefix & ".sse" & $idx)
      let exNode = getField(ev, "example")
      let exJson = if exNode != nil: toPrettyJson(exNode)
                   else: synthesizeSampleJson(dataNode)
      result.add OpenApiSseEvent(
        eventName: (if fieldStr(ev, "event").len > 0: fieldStr(ev, "event") else: "message"),
        summary: fieldStr(ev, "summary"),
        retryMs: fieldInt(ev, "retry", -1),
        dataSchema: dataNode,
        exampleJson: exJson)
    return

  let itemSchemaNode = getField(mediaVal, "itemSchema")
  if itemSchemaNode != nil:
    let built = buildJsonSchemaNode(itemSchemaNode, components,
      initHashSet[string](), pathPrefix & ".itemSchema")
    # If itemSchema defines properties `event` + `data`, or `oneOf` variants of events:
    if built.kind in {skOneOf, skAnyOf} and built.variants.len > 0:
      for idx, v in built.variants:
        var evName = variantDisplayLabel(built, idx)
        var dataSch = v
        for p in v.properties:
          if p.name == "event" and p.schema != nil and p.schema.constraints.constVal.len > 0:
            evName = p.schema.constraints.constVal.strip(chars = {'"'})
          elif p.name == "data" and p.schema != nil:
            dataSch = p.schema
        result.add OpenApiSseEvent(
          eventName: evName,
          summary: v.description,
          retryMs: -1,
          dataSchema: dataSch,
          exampleJson: synthesizeSampleJson(dataSch))
    else:
      var evName = "message"
      var dataSch = built
      for p in built.properties:
        if p.name == "event" and p.schema != nil and p.schema.constraints.constVal.len > 0:
          evName = p.schema.constraints.constVal.strip(chars = {'"'})
        elif p.name == "data" and p.schema != nil:
          dataSch = p.schema
      result.add OpenApiSseEvent(
        eventName: evName,
        summary: built.description,
        retryMs: -1,
        dataSchema: dataSch,
        exampleJson: synthesizeSampleJson(dataSch))

proc parseMediaTypes(contentNode: SpecNode; components: Table[string, SpecNode];
                     pathPrefix: string): seq[OpenApiMediaType] =
  if contentNode == nil or contentNode.kind != snkMap: return @[]
  for f in contentNode.fields:
    if f.val == nil or f.val.kind != snkMap: continue
    let rawSchema = getField(f.val, "schema")
    let rawItemSchema = getField(f.val, "itemSchema")
    let effectiveRaw = if rawSchema != nil: rawSchema else: rawItemSchema
    let schemaNode = buildJsonSchemaNode(effectiveRaw, components,
      initHashSet[string](), pathPrefix & "." & f.key)
    var exJson = ""
    let exNode = getField(f.val, "example")
    if exNode != nil:
      exJson = toPrettyJson(exNode)
    else:
      let exsNode = getField(f.val, "examples")
      if exsNode != nil and exsNode.kind == snkMap and exsNode.fields.len > 0:
        let v = getField(exsNode.fields[0].val, "value")
        if v != nil: exJson = toPrettyJson(v)
    let sseEvents =
      if f.key.toLowerAscii().startsWith("text/event-stream"):
        parseSseEvents(f.val, components, pathPrefix & "." & f.key)
      else: @[]
    result.add OpenApiMediaType(
      contentType: f.key,
      schemaNode: schemaNode,
      exampleJson: exJson,
      sseEvents: sseEvents)

proc parseHeaders(respVal: SpecNode; components: Table[string, SpecNode];
                  pathPrefix: string): seq[OpenApiHeaderSpec] =
  let hNode = getField(respVal, "headers")
  if hNode == nil or hNode.kind != snkMap: return @[]
  for f in hNode.fields:
    if f.val == nil or f.val.kind != snkMap: continue
    result.add OpenApiHeaderSpec(
      name: f.key,
      description: fieldStr(f.val, "description"),
      required: fieldBool(f.val, "required", false),
      schemaNode: buildJsonSchemaNode(getField(f.val, "schema"), components,
        initHashSet[string](), pathPrefix & ".hdr." & f.key))

proc firstContentSchema(contentNode: SpecNode; components: Table[string, SpecNode];
                        pathPrefix: string):
    tuple[contentType: string, schema: OpenApiSchema, schemaNode: JsonSchemaNode] =
  if contentNode == nil or contentNode.kind != snkMap or contentNode.fields.len == 0:
    return ("", nil, nil)
  var chosen = contentNode.fields[0]
  for f in contentNode.fields:
    if f.key == "application/json":
      chosen = f
      break
  let rawSchema = getField(chosen.val, "schema")
  (chosen.key,
   buildLegacySchema(rawSchema, components, initHashSet[string]()),
   buildJsonSchemaNode(rawSchema, components, initHashSet[string](), pathPrefix))

proc buildParameter(node: SpecNode; components: Table[string, SpecNode];
                    opKey: string): OpenApiParameter =
  let pName = fieldStr(node, "name")
  let rawSchema = getField(node, "schema")
  OpenApiParameter(
    name: pName,
    location: fieldStr(node, "in"),
    description: fieldStr(node, "description"),
    required: fieldBool(node, "required", false),
    deprecated: fieldBool(node, "deprecated", false),
    schema: buildLegacySchema(rawSchema, components, initHashSet[string]()),
    schemaNode: buildJsonSchemaNode(rawSchema, components, initHashSet[string](),
      opKey & ".param." & pName))

proc buildOperation(httpMethod, path: string; node: SpecNode;
                    pathLevelParams: seq[OpenApiParameter];
                    components: Table[string, SpecNode]): OpenApiOperation =
  let opId = fieldStr(node, "operationId")
  let opKey = if opId.len > 0: opId else: httpMethod & "_" & path
  result = OpenApiOperation(
    httpMethod: httpMethod,
    path: path,
    operationId: opId,
    summary: fieldStr(node, "summary"),
    description: fieldStr(node, "description"),
    deprecated: fieldBool(node, "deprecated", false),
    deprecatedReason: fieldStr(node, "x-deprecated-reason"),
    rateLimitNotes: fieldStr(node, "x-rate-limit"))
  result.parameters = pathLevelParams

  let tagsNode = getField(node, "tags")
  if tagsNode != nil and tagsNode.kind == snkSeq:
    for t in tagsNode.items:
      let ts = scalarStr(t)
      if ts.len > 0: result.tags.add ts

  if hasField(node, "security"):
    result.securityExplicit = true
    result.security = parseSecurityReqs(getField(node, "security"))

  let params = getField(node, "parameters")
  if params != nil and params.kind == snkSeq:
    for p in params.items:
      result.parameters.add buildParameter(p, components, opKey)

  let rb = getField(node, "requestBody")
  if rb != nil and rb.kind == snkMap:
    let contentNode = getField(rb, "content")
    let (ct, schema, schemaNode) = firstContentSchema(contentNode, components, opKey & ".req")
    result.requestBody = OpenApiRequestBody(
      present: true,
      description: fieldStr(rb, "description"),
      required: fieldBool(rb, "required", false),
      contentType: ct,
      schema: schema,
      schemaNode: schemaNode)
    result.requestMediaTypes = parseMediaTypes(contentNode, components, opKey & ".req")

  let responses = getField(node, "responses")
  if responses != nil and responses.kind == snkMap:
    for f in responses.fields:
      let contentNode = getField(f.val, "content")
      let (ct, schema, _) = firstContentSchema(contentNode, components, opKey & ".resp." & f.key)
      result.responses.add OpenApiResponse(
        statusCode: f.key,
        description: fieldStr(f.val, "description"),
        contentType: ct,
        schema: schema,
        mediaTypes: parseMediaTypes(contentNode, components, opKey & ".resp." & f.key),
        headers: parseHeaders(f.val, components, opKey & ".resp." & f.key))

proc buildSpec(root: SpecNode): OpenApiIngest =
  if root == nil or root.kind != snkMap:
    return OpenApiIngest(ok: false, errors: @["spec root is not a mapping"])

  var spec = OpenApiSpec()
  var errors: seq[string] = @[]

  if not hasField(root, "openapi") and not hasField(root, "swagger"):
    errors.add "missing required \"openapi\" version field"
  else:
    spec.openapiVersion = fieldStr(root, "openapi")
    if spec.openapiVersion.len == 0: spec.openapiVersion = fieldStr(root, "swagger")

  let info = getField(root, "info")
  spec.title = fieldStr(info, "title")
  spec.version = fieldStr(info, "version")
  spec.description = fieldStr(info, "description")

  let servers = getField(root, "servers")
  if servers != nil and servers.kind == snkSeq:
    for s in servers.items:
      let url = fieldStr(s, "url")
      if url.len > 0: spec.servers.add url

  let tagsNode = getField(root, "tags")
  if tagsNode != nil and tagsNode.kind == snkSeq:
    for t in tagsNode.items:
      if t == nil or t.kind != snkMap: continue
      let ext = getField(t, "externalDocs")
      let extUrl = safeDocUrl(fieldStr(ext, "url"))
      spec.tags.add OpenApiTag(
        name: fieldStr(t, "name"),
        description: fieldStr(t, "description"),
        externalDocsUrl: extUrl)

  spec.defaultSecurity = parseSecurityReqs(getField(root, "security"))

  var components = initTable[string, SpecNode]()
  let comps = getField(root, "components")
  spec.securitySchemes = parseSecuritySchemes(comps)
  let schemasNode = getField(comps, "schemas")
  if schemasNode != nil and schemasNode.kind == snkMap:
    for f in schemasNode.fields:
      components[f.key] = f.val
    for f in schemasNode.fields:
      spec.schemas.add OpenApiProperty(
        name: f.key,
        schema: buildLegacySchema(f.val, components, initHashSet[string]()))
      spec.schemaNodes.add (f.key,
        buildJsonSchemaNode(f.val, components, initHashSet[string](), "comp." & f.key))

  let paths = getField(root, "paths")
  if paths == nil or paths.kind != snkMap:
    errors.add "missing or invalid \"paths\" object"
  else:
    for pathField in paths.fields:
      let path = pathField.key
      let pathItem = pathField.val
      if pathItem == nil or pathItem.kind != snkMap: continue
      var pathParams: seq[OpenApiParameter] = @[]
      let pp = getField(pathItem, "parameters")
      if pp != nil and pp.kind == snkSeq:
        for p in pp.items:
          pathParams.add buildParameter(p, components, "path_" & path)
      for opField in pathItem.fields:
        if opField.key.toLowerAscii() in httpMethods:
          spec.operations.add buildOperation(
            opField.key.toLowerAscii(), path, opField.val, pathParams, components)

  OpenApiIngest(ok: errors.len == 0, spec: spec, errors: errors)

proc ingestOpenApi*(raw: string; sourcePath: string = ""): OpenApiIngest =
  if raw.strip().len == 0:
    return OpenApiIngest(ok: false, errors: @["empty spec document"])
  var root: SpecNode
  try:
    root = parseSpecDocument(raw, sourcePath)
  except CatchableError as e:
    return OpenApiIngest(ok: false, errors: @["failed to parse spec: " & e.msg])
  except:
    return OpenApiIngest(ok: false, errors: @["failed to parse spec: " & getCurrentExceptionMsg()])
  try:
    result = buildSpec(root)
  except CatchableError as e:
    result = OpenApiIngest(ok: false, errors: @["failed to build model: " & e.msg])
  except:
    result = OpenApiIngest(ok: false, errors: @["failed to build model: " & getCurrentExceptionMsg()])
