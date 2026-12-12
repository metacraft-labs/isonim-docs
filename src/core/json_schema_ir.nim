## isonim-docs Layer 3 — Shared JSON Schema IR (Draft-07 & 2020-12 / OAS 3.1)
## consumed by both `RpcMcpReferenceVM` and `ApiReferenceVM`.
##
## Pure, dual-target (`nim c` & `nim js`), zero DOM/CSS/OS imports.

import std/[strutils, tables, sets]
import ./spec_node

type
  SchemaKind* = enum
    skObject
    skArray
    skString
    skInteger
    skNumber
    skBoolean
    skNull
    skAny
    skOneOf
    skAnyOf
    skAllOf
    skCycleRef        ## breaks recursive $ref loops cleanly

  AdditionalPropsKind* = enum
    apkUnspecified    ## omitted in schema
    apkForbidden      ## additionalProperties: false (closed object)
    apkAny            ## additionalProperties: true (open dictionary)
    apkSchema         ## additionalProperties: { ... } (typed dictionary)

  SchemaConstraint* = object
    minLength*: int           ## -1 if unset
    maxLength*: int           ## -1 if unset
    pattern*: string
    format*: string           ## uri, uuid, date-time, int64, ...
    minimum*: string          ## inclusive lower bound (raw numeric string)
    maximum*: string          ## inclusive upper bound (raw numeric string)
    exclusiveMinimum*: string ## exclusive lower bound (Draft-07/2020-12/OAS 3.1)
    exclusiveMaximum*: string ## exclusive upper bound
    minItems*: int            ## -1 if unset
    maxItems*: int            ## -1 if unset
    uniqueItems*: bool
    constVal*: string         ## canonical JSON literal if const, else ""
    enumValues*: seq[string]  ## canonical JSON literals

  SchemaDiscriminator* = object
    propertyName*: string
    mapping*: seq[tuple[tagValue: string, variantIndex: int]]

  SchemaProperty* = object
    name*: string
    required*: bool
    deprecated*: bool
    readOnly*: bool
    writeOnly*: bool
    description*: string
    schema*: JsonSchemaNode

  JsonSchemaNode* = ref object
    id*: string                    ## deterministic path key (e.g. "params.config")
    title*: string
    refName*: string               ## component name when originating from $ref
    kind*: SchemaKind
    nullable*: bool
    deprecated*: bool
    description*: string
    defaultJson*: string           ## canonical JSON literal or ""
    exampleJson*: string           ## canonical JSON literal or ""
    constraints*: SchemaConstraint
    properties*: seq[SchemaProperty]
    additionalPropsKind*: AdditionalPropsKind
    additionalSchema*: JsonSchemaNode ## non-nil iff additionalPropsKind == apkSchema
    items*: JsonSchemaNode         ## element schema for skArray
    variants*: seq[JsonSchemaNode] ## branches for skOneOf / skAnyOf / skAllOf
    discriminator*: SchemaDiscriminator

proc defaultSchemaConstraint*(): SchemaConstraint =
  SchemaConstraint(minLength: -1, maxLength: -1, minItems: -1, maxItems: -1)

proc newSchemaNode*(id = ""; kind = skAny): JsonSchemaNode =
  JsonSchemaNode(id: id, kind: kind, constraints: defaultSchemaConstraint())

proc parseSchemaKindStr(t: string): SchemaKind =
  case t.toLowerAscii()
  of "object": skObject
  of "array": skArray
  of "string": skString
  of "integer": skInteger
  of "number": skNumber
  of "boolean": skBoolean
  of "null": skNull
  else: skAny

proc refShortName(refStr: string): string =
  let slash = refStr.rfind('/')
  if slash >= 0: refStr[slash + 1 .. ^1] else: refStr

proc extractConstraint(node: SpecNode): SchemaConstraint =
  result = defaultSchemaConstraint()
  if node == nil or node.kind != snkMap: return
  result.minLength = fieldInt(node, "minLength", -1)
  result.maxLength = fieldInt(node, "maxLength", -1)
  result.pattern = fieldStr(node, "pattern")
  result.format = fieldStr(node, "format")
  let minNode = getField(node, "minimum")
  if minNode != nil and minNode.kind in {snkNumber, snkString}:
    result.minimum = scalarStr(minNode)
  let maxNode = getField(node, "maximum")
  if maxNode != nil and maxNode.kind in {snkNumber, snkString}:
    result.maximum = scalarStr(maxNode)
  let exMin = getField(node, "exclusiveMinimum")
  if exMin != nil:
    if exMin.kind in {snkNumber, snkString}:
      result.exclusiveMinimum = scalarStr(exMin)
    elif exMin.kind == snkBool and exMin.boolVal and result.minimum.len > 0:
      result.exclusiveMinimum = result.minimum
      result.minimum = ""
  let exMax = getField(node, "exclusiveMaximum")
  if exMax != nil:
    if exMax.kind in {snkNumber, snkString}:
      result.exclusiveMaximum = scalarStr(exMax)
    elif exMax.kind == snkBool and exMax.boolVal and result.maximum.len > 0:
      result.exclusiveMaximum = result.maximum
      result.maximum = ""
  result.minItems = fieldInt(node, "minItems", -1)
  result.maxItems = fieldInt(node, "maxItems", -1)
  result.uniqueItems = fieldBool(node, "uniqueItems", false)
  let constNode = getField(node, "const")
  if constNode != nil:
    result.constVal = toJsonLiteral(constNode)
  let enumNode = getField(node, "enum")
  if enumNode != nil and enumNode.kind == snkSeq:
    for it in enumNode.items:
      result.enumValues.add toJsonLiteral(it)

proc buildJsonSchemaNode*(node: SpecNode;
                          components: Table[string, SpecNode] = initTable[string, SpecNode]();
                          resolving: HashSet[string] = initHashSet[string]();
                          pathId: string = "root"): JsonSchemaNode =
  if node == nil:
    return newSchemaNode(pathId, skAny)
  if node.kind == snkBool:
    return newSchemaNode(pathId, if node.boolVal: skAny else: skNull)
  if node.kind != snkMap:
    return newSchemaNode(pathId, parseSchemaKindStr(scalarStr(node)))

  # 1. Local $ref resolution with cycle detection.
  let refNode = getField(node, "$ref")
  if refNode != nil and refNode.kind == snkString:
    let name = refShortName(refNode.strVal)
    if name in resolving:
      return JsonSchemaNode(
        id: pathId,
        refName: name,
        title: name,
        kind: skCycleRef,
        description: fieldStr(node, "description"),
        constraints: defaultSchemaConstraint())
    if components.hasKey(name):
      var nextResolving = resolving
      nextResolving.incl name
      result = buildJsonSchemaNode(components[name], components, nextResolving, pathId)
      if result.refName.len == 0:
        result.refName = name
      if result.title.len == 0:
        result.title = name
      # Sibling description/deprecated override (OAS 3.1 / JSON Schema 2020-12)
      let sibDesc = fieldStr(node, "description")
      if sibDesc.len > 0: result.description = sibDesc
      if fieldBool(node, "deprecated", false): result.deprecated = true
      if fieldBool(node, "nullable", false): result.nullable = true
      return result
    return JsonSchemaNode(
      id: pathId,
      refName: name,
      title: name,
      kind: skObject,
      description: fieldStr(node, "description"),
      constraints: defaultSchemaConstraint())

  result = newSchemaNode(pathId, skAny)
  result.title = fieldStr(node, "title")
  result.description = fieldStr(node, "description")
  result.deprecated = fieldBool(node, "deprecated", false)
  result.nullable = fieldBool(node, "nullable", false)
  result.constraints = extractConstraint(node)

  let defNode = getField(node, "default")
  if defNode != nil:
    result.defaultJson = toJsonLiteral(defNode)
  let exNode = getField(node, "example")
  if exNode != nil:
    result.exampleJson = toJsonLiteral(exNode)
  else:
    let exsNode = getField(node, "examples")
    if exsNode != nil and exsNode.kind == snkSeq and exsNode.items.len > 0:
      result.exampleJson = toJsonLiteral(exsNode.items[0])

  # 2. Type handling (supports scalar string OR OAS 3.1 type array `["string", "null"]`).
  let typeNode = getField(node, "type")
  var typeSpecified = false
  if typeNode != nil:
    if typeNode.kind == snkString:
      result.kind = parseSchemaKindStr(typeNode.strVal)
      typeSpecified = true
    elif typeNode.kind == snkSeq:
      var primaryTypes: seq[string] = @[]
      for item in typeNode.items:
        let ts = scalarStr(item).toLowerAscii()
        if ts == "null":
          result.nullable = true
        elif ts.len > 0:
          primaryTypes.add ts
      if primaryTypes.len == 1:
        result.kind = parseSchemaKindStr(primaryTypes[0])
        typeSpecified = true
      elif primaryTypes.len > 1:
        result.kind = skAnyOf
        typeSpecified = true
        for idx, pt in primaryTypes:
          result.variants.add newSchemaNode(pathId & ".t" & $idx, parseSchemaKindStr(pt))
      elif result.nullable:
        result.kind = skNull
        typeSpecified = true

  # 3. `allOf` deterministic flattening preserving `refName` provenance.
  let allOfNode = getField(node, "allOf")
  if allOfNode != nil and allOfNode.kind == snkSeq and allOfNode.items.len > 0:
    var seenProps = initTable[string, int]()
    var refNames: seq[string] = @[]
    var mergedKind = skObject
    for idx, sub in allOfNode.items:
      let built = buildJsonSchemaNode(sub, components, resolving, pathId & ".allOf" & $idx)
      if built.refName.len > 0 and built.refName notin refNames:
        refNames.add built.refName
      if built.kind != skObject and built.properties.len == 0 and result.properties.len == 0:
        mergedKind = built.kind
      if built.description.len > 0 and result.description.len == 0:
        result.description = built.description
      for p in built.properties:
        if seenProps.hasKey(p.name):
          let existingIdx = seenProps[p.name]
          if p.required: result.properties[existingIdx].required = true
          if p.description.len > 0 and result.properties[existingIdx].description.len == 0:
            result.properties[existingIdx].description = p.description
        else:
          seenProps[p.name] = result.properties.len
          result.properties.add p
    if result.properties.len > 0:
      result.kind = skObject
    elif not typeSpecified:
      result.kind = mergedKind
    if refNames.len > 0 and result.refName.len == 0:
      result.refName = refNames.join(" & ")

  # 4. `oneOf` / `anyOf` + `discriminator`.
  let oneOfNode = getField(node, "oneOf")
  let anyOfNode = getField(node, "anyOf")
  if oneOfNode != nil and oneOfNode.kind == snkSeq and oneOfNode.items.len > 0:
    result.kind = skOneOf
    for idx, v in oneOfNode.items:
      result.variants.add buildJsonSchemaNode(v, components, resolving, pathId & ".v" & $idx)
  elif anyOfNode != nil and anyOfNode.kind == snkSeq and anyOfNode.items.len > 0:
    result.kind = skAnyOf
    for idx, v in anyOfNode.items:
      result.variants.add buildJsonSchemaNode(v, components, resolving, pathId & ".v" & $idx)

  let discNode = getField(node, "discriminator")
  if discNode != nil and discNode.kind == snkMap:
    result.discriminator.propertyName = fieldStr(discNode, "propertyName")
    let mapNode = getField(discNode, "mapping")
    if mapNode != nil and mapNode.kind == snkMap:
      for f in mapNode.fields:
        let targetRef = refShortName(scalarStr(f.val))
        for idx, variant in result.variants:
          if variant.refName == targetRef or variant.title == targetRef:
            result.discriminator.mapping.add (f.key, idx)
            break
    elif result.discriminator.propertyName.len > 0:
      # Auto-infer discriminator mapping from variant const/enum on propertyName or refName.
      for idx, variant in result.variants:
        var tag = ""
        for p in variant.properties:
          if p.name == result.discriminator.propertyName and p.schema != nil:
            if p.schema.constraints.constVal.len > 0:
              tag = p.schema.constraints.constVal.strip(chars = {'"'})
            elif p.schema.constraints.enumValues.len == 1:
              tag = p.schema.constraints.enumValues[0].strip(chars = {'"'})
        if tag.len == 0:
          tag = if variant.refName.len > 0: variant.refName
                elif variant.title.len > 0: variant.title
                else: "Variant " & $(idx + 1)
        result.discriminator.mapping.add (tag, idx)

  # 5. Required set + direct object properties.
  var reqSet = initHashSet[string]()
  let reqNode = getField(node, "required")
  if reqNode != nil and reqNode.kind == snkSeq:
    for it in reqNode.items:
      let s = scalarStr(it)
      if s.len > 0: reqSet.incl s

  # Update required flags on any allOf-merged properties too.
  for i in 0 ..< result.properties.len:
    if result.properties[i].name in reqSet:
      result.properties[i].required = true

  let propsNode = getField(node, "properties")
  if propsNode != nil and propsNode.kind == snkMap:
    if not typeSpecified and result.kind notin {skOneOf, skAnyOf}:
      result.kind = skObject
    for f in propsNode.fields:
      let propPath = pathId & "." & f.key
      let propSchema = buildJsonSchemaNode(f.val, components, resolving, propPath)
      let pDesc = if propSchema.description.len > 0: propSchema.description else: fieldStr(f.val, "description")
      let prop = SchemaProperty(
        name: f.key,
        required: f.key in reqSet,
        deprecated: propSchema.deprecated or fieldBool(f.val, "deprecated", false),
        readOnly: fieldBool(f.val, "readOnly", false),
        writeOnly: fieldBool(f.val, "writeOnly", false),
        description: pDesc,
        schema: propSchema)
      var replaced = false
      for i in 0 ..< result.properties.len:
        if result.properties[i].name == f.key:
          result.properties[i] = prop
          replaced = true
          break
      if not replaced:
        result.properties.add prop

  # 6. `additionalProperties` 4-state handling.
  let addProps = getField(node, "additionalProperties")
  if addProps != nil:
    if addProps.kind == snkBool:
      result.additionalPropsKind = if addProps.boolVal: apkAny else: apkForbidden
    elif addProps.kind == snkMap:
      result.additionalPropsKind = apkSchema
      result.additionalSchema = buildJsonSchemaNode(addProps, components, resolving, pathId & ".*")
      if not typeSpecified and result.kind == skAny:
        result.kind = skObject

  # 7. Array `items`.
  let itemsNode = getField(node, "items")
  if itemsNode != nil:
    if not typeSpecified and result.kind notin {skOneOf, skAnyOf}:
      result.kind = skArray
    result.items = buildJsonSchemaNode(itemsNode, components, resolving, pathId & "[]")

proc schemaKindLabel*(node: JsonSchemaNode): string =
  if node == nil: return "any"
  if node.kind == skCycleRef:
    return (if node.refName.len > 0: node.refName else: "object") & " (recursive)"
  if node.refName.len > 0 and node.kind in {skObject, skOneOf, skAnyOf, skAllOf}:
    result = node.refName
  else:
    case node.kind
    of skObject: result = "object"
    of skArray:
      if node.items != nil:
        result = schemaKindLabel(node.items) & "[]"
      else:
        result = "array"
    of skString: result = "string"
    of skInteger: result = "integer"
    of skNumber: result = "number"
    of skBoolean: result = "boolean"
    of skNull: result = "null"
    of skAny: result = "any"
    of skOneOf: result = "oneOf"
    of skAnyOf: result = "anyOf"
    of skAllOf: result = "allOf"
    of skCycleRef: result = "object"
  if node.constraints.format.len > 0 and node.kind in {skString, skInteger, skNumber}:
    result.add " (" & node.constraints.format & ")"
  if node.nullable:
    result.add " | null"

proc variantDisplayLabel*(parent: JsonSchemaNode; idx: int): string =
  if parent == nil or idx < 0 or idx >= parent.variants.len:
    return "Option " & $(idx + 1)
  for m in parent.discriminator.mapping:
    if m.variantIndex == idx and m.tagValue.len > 0:
      return m.tagValue
  let v = parent.variants[idx]
  if v.title.len > 0: return v.title
  if v.refName.len > 0: return v.refName
  schemaKindLabel(v)

proc synthesizeSampleJson*(node: JsonSchemaNode;
                           unionBranches: Table[string, int] = initTable[string, int]();
                           depth: int = 0; pretty: bool = true): string =
  ## Synthesizes a realistic JSON literal from `node`, honoring `exampleJson`,
  ## `constVal`, `defaultJson`, `enumValues`, `format`, and the active
  ## `oneOf` / `anyOf` branch index in `unionBranches`.
  if node == nil or depth > 6:
    return "null"
  if node.kind in {skOneOf, skAnyOf} and node.variants.len > 0:
    let rawIdx = unionBranches.getOrDefault(node.id, 0)
    let idx = if rawIdx >= 0 and rawIdx < node.variants.len: rawIdx else: 0
    return synthesizeSampleJson(node.variants[idx], unionBranches, depth, pretty)
  if node.exampleJson.len > 0:
    return node.exampleJson
  if node.constraints.constVal.len > 0:
    return node.constraints.constVal
  if node.defaultJson.len > 0:
    return node.defaultJson
  if node.constraints.enumValues.len > 0:
    return node.constraints.enumValues[0]

  case node.kind
  of skCycleRef: "{}"
  of skNull: "null"
  of skBoolean: "true"
  of skInteger:
    if node.constraints.minimum.len > 0: node.constraints.minimum
    else: "42"
  of skNumber:
    if node.constraints.minimum.len > 0: node.constraints.minimum
    else: "1.0"
  of skString:
    case node.constraints.format
    of "uuid": "\"550e8400-e29b-41d4-a716-446655440000\""
    of "date-time": "\"2026-12-12T10:30:00Z\""
    of "date": "\"2026-12-12\""
    of "uri", "url": "\"https://api.metacraft-labs.com/v1\""
    of "email": "\"dev@metacraft-labs.com\""
    else: "\"string\""
  of skArray:
    if node.items != nil and depth < 5:
      let elem = synthesizeSampleJson(node.items, unionBranches, depth + 1, pretty)
      if pretty:
        let pad = " ".repeat((depth + 1) * 2)
        let closePad = " ".repeat(depth * 2)
        "[\n" & pad & elem & "\n" & closePad & "]"
      else:
        "[" & elem & "]"
    else:
      "[]"
  of skObject:
    if node.properties.len == 0:
      if node.additionalPropsKind == apkSchema and node.additionalSchema != nil and depth < 5:
        let v = synthesizeSampleJson(node.additionalSchema, unionBranches, depth + 1, pretty)
        if pretty:
          let pad = " ".repeat((depth + 1) * 2)
          let closePad = " ".repeat(depth * 2)
          "{\n" & pad & "\"key\": " & v & "\n" & closePad & "}"
        else:
          "{\"key\": " & v & "}"
      else:
        "{}"
    else:
      var parts: seq[string] = @[]
      let pad = " ".repeat((depth + 1) * 2)
      let closePad = " ".repeat(depth * 2)
      for p in node.properties:
        if p.readOnly and depth == 0:
          discard # still show in samples so examples remain informative
        let val = synthesizeSampleJson(p.schema, unionBranches, depth + 1, pretty)
        if pretty:
          parts.add pad & escapeJsonLit(p.name) & ": " & val
        else:
          parts.add escapeJsonLit(p.name) & ": " & val
      if pretty:
        "{\n" & parts.join(",\n") & "\n" & closePad & "}"
      else:
        "{ " & parts.join(", ") & " }"
  of skOneOf, skAnyOf, skAllOf, skAny:
    "{}"
