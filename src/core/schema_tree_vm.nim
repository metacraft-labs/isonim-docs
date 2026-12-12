## isonim-docs Layer 3 — Shared Interactive JSON Schema Tree ViewModel
## projection (`schema_tree_vm.nim`).
##
## Consumed by both `RpcMcpReferenceVM` (with `schemaAnchorPrefix = "rpc-schema-"`)
## and `ApiReferenceVM` (with `schemaAnchorPrefix = "api-schema-"`).
## Pure, dual-target (`nim c` & `nim js`), zero DOM/CSS/OS imports.

import std/[strutils, tables, sets]
import isonim/content/anchors
import ./json_schema_ir

type
  SchemaTreeUnionTab* = object
    index*: int
    label*: string
    selected*: bool
    discriminatorValue*: string

  SchemaTreeRow* = object
    path*: string
    name*: string
    typeLabel*: string
    description*: string
    required*: bool
    nullable*: bool
    deprecated*: bool
    readOnly*: bool
    writeOnly*: bool
    defaultJson*: string
    exampleJson*: string
    constraintChips*: seq[string]
    depth*: int
    expandable*: bool
    expanded*: bool
    cycleTargetHref*: string       ## non-empty for skCycleRef -> `#<prefix><slug>`
    unionKind*: string             ## "oneOf" | "anyOf" | ""
    discriminatorProp*: string
    unionTabs*: seq[SchemaTreeUnionTab]
    children*: seq[SchemaTreeRow]

  SchemaTreeViewModel* = object
    rootPath*: string
    title*: string
    typeLabel*: string
    description*: string
    unionKind*: string
    discriminatorProp*: string
    unionTabs*: seq[SchemaTreeUnionTab]
    additionalPropsNote*: string
    rows*: seq[SchemaTreeRow]

proc formatConstraintChips*(c: SchemaConstraint): seq[string] =
  if c.constVal.len > 0:
    result.add "const: " & c.constVal
  if c.minLength >= 0:
    result.add "minLength: " & $c.minLength
  if c.maxLength >= 0:
    result.add "maxLength: " & $c.maxLength
  if c.pattern.len > 0:
    result.add "pattern: /" & c.pattern & "/"
  if c.minimum.len > 0:
    result.add "min: " & c.minimum
  if c.exclusiveMinimum.len > 0:
    result.add "> " & c.exclusiveMinimum
  if c.maximum.len > 0:
    result.add "max: " & c.maximum
  if c.exclusiveMaximum.len > 0:
    result.add "< " & c.exclusiveMaximum
  if c.minItems >= 0:
    result.add "minItems: " & $c.minItems
  if c.maxItems >= 0:
    result.add "maxItems: " & $c.maxItems
  if c.uniqueItems:
    result.add "uniqueItems"
  if c.enumValues.len > 0:
    let shown =
      if c.enumValues.len <= 6: c.enumValues.join(" | ")
      else: c.enumValues[0 ..< 6].join(" | ") & " | …"
    result.add "enum: " & shown

proc buildUnionTabs(node: JsonSchemaNode; unionBranches: Table[string, int]):
    tuple[activeIdx: int, tabs: seq[SchemaTreeUnionTab]] =
  if node == nil or node.variants.len == 0:
    return (0, @[])
  let rawIdx = unionBranches.getOrDefault(node.id, 0)
  let active = if rawIdx >= 0 and rawIdx < node.variants.len: rawIdx else: 0
  result.activeIdx = active
  for idx in 0 ..< node.variants.len:
    var discVal = ""
    for m in node.discriminator.mapping:
      if m.variantIndex == idx:
        discVal = m.tagValue
        break
    result.tabs.add SchemaTreeUnionTab(
      index: idx,
      label: variantDisplayLabel(node, idx),
      selected: idx == active,
      discriminatorValue: discVal)

proc schemaComponentHref*(schemaAnchorPrefix, refName: string): string =
  if refName.len == 0: return ""
  "#" & schemaAnchorPrefix & slugifyHeadingText(refName)

proc resolveChildRows(node: JsonSchemaNode; expanded: HashSet[string];
                      unionBranches: Table[string, int];
                      schemaAnchorPrefix: string; depth: int): seq[SchemaTreeRow]

proc buildRow(name: string; propSchema: JsonSchemaNode;
              required, deprecated, readOnly, writeOnly: bool;
              descOverride: string;
              expanded: HashSet[string];
              unionBranches: Table[string, int];
              schemaAnchorPrefix: string; depth: int): SchemaTreeRow =
  let s = if propSchema != nil: propSchema else: newSchemaNode(name, skAny)
  let path = if s.id.len > 0: s.id else: name
  result = SchemaTreeRow(
    path: path,
    name: name,
    typeLabel: schemaKindLabel(s),
    description: (if descOverride.len > 0: descOverride else: s.description),
    required: required,
    nullable: s.nullable,
    deprecated: deprecated or s.deprecated,
    readOnly: readOnly,
    writeOnly: writeOnly,
    defaultJson: s.defaultJson,
    exampleJson: s.exampleJson,
    constraintChips: formatConstraintChips(s.constraints),
    depth: depth)

  if s.kind == skCycleRef:
    result.cycleTargetHref = schemaComponentHref(schemaAnchorPrefix, s.refName)
    return result

  if depth >= 6:
    return result

  # Inspect child structure (object properties, array of objects/unions, unions, typed map).
  var targetForChildren = s
  if s.kind == skArray and s.items != nil:
    if s.items.kind == skCycleRef:
      result.cycleTargetHref = schemaComponentHref(schemaAnchorPrefix, s.items.refName)
      return result
    targetForChildren = s.items

  if targetForChildren.kind in {skOneOf, skAnyOf} and targetForChildren.variants.len > 0:
    result.unionKind = if targetForChildren.kind == skOneOf: "oneOf" else: "anyOf"
    result.discriminatorProp = targetForChildren.discriminator.propertyName
    let (activeIdx, tabs) = buildUnionTabs(targetForChildren, unionBranches)
    result.unionTabs = tabs
    result.expandable = true
    result.expanded = (depth == 0) or (path in expanded) or (targetForChildren.id in expanded)
    result.children = resolveChildRows(
      targetForChildren.variants[activeIdx], expanded, unionBranches, schemaAnchorPrefix, depth + 1)
  elif targetForChildren.properties.len > 0 or
       (targetForChildren.additionalPropsKind == apkSchema and targetForChildren.additionalSchema != nil):
    result.expandable = true
    result.expanded = (depth == 0) or (path in expanded)
    result.children = resolveChildRows(
      targetForChildren, expanded, unionBranches, schemaAnchorPrefix, depth + 1)

proc resolveChildRows(node: JsonSchemaNode; expanded: HashSet[string];
                      unionBranches: Table[string, int];
                      schemaAnchorPrefix: string; depth: int): seq[SchemaTreeRow] =
  if node == nil or depth > 6: return @[]
  var target = node
  if node.kind == skArray and node.items != nil:
    target = node.items
  if target.kind in {skOneOf, skAnyOf} and target.variants.len > 0:
    let (activeIdx, _) = buildUnionTabs(target, unionBranches)
    target = target.variants[activeIdx]

  for p in target.properties:
    result.add buildRow(
      p.name, p.schema, p.required, p.deprecated, p.readOnly, p.writeOnly,
      p.description, expanded, unionBranches, schemaAnchorPrefix, depth)

  if target.additionalPropsKind == apkSchema and target.additionalSchema != nil:
    result.add buildRow(
      "<additionalProperties>", target.additionalSchema,
      required = false, deprecated = false, readOnly = false, writeOnly = false,
      descOverride = target.additionalSchema.description,
      expanded = expanded, unionBranches = unionBranches,
      schemaAnchorPrefix = schemaAnchorPrefix, depth = depth)

proc resolveSchemaTree*(node: JsonSchemaNode;
                        expanded: HashSet[string] = initHashSet[string]();
                        unionBranches: Table[string, int] = initTable[string, int]();
                        schemaAnchorPrefix: string = "api-schema-"): SchemaTreeViewModel =
  if node == nil:
    return SchemaTreeViewModel(title: "schema", typeLabel: "any")
  result.rootPath = node.id
  result.title =
    if node.title.len > 0: node.title
    elif node.refName.len > 0: node.refName
    else: schemaKindLabel(node)
  result.typeLabel = schemaKindLabel(node)
  result.description = node.description

  case node.additionalPropsKind
  of apkForbidden: result.additionalPropsNote = "Closed object (additionalProperties: false)"
  of apkAny: result.additionalPropsNote = "Open dictionary (additionalProperties: true)"
  of apkSchema: result.additionalPropsNote = "Typed dictionary values"
  of apkUnspecified: discard

  if node.kind in {skOneOf, skAnyOf} and node.variants.len > 0:
    result.unionKind = if node.kind == skOneOf: "oneOf" else: "anyOf"
    result.discriminatorProp = node.discriminator.propertyName
    let (activeIdx, tabs) = buildUnionTabs(node, unionBranches)
    result.unionTabs = tabs
    let branch = node.variants[activeIdx]
    result.rows = resolveChildRows(branch, expanded, unionBranches, schemaAnchorPrefix, 0)
  else:
    result.rows = resolveChildRows(node, expanded, unionBranches, schemaAnchorPrefix, 0)

proc collectAllSchemaPaths*(node: JsonSchemaNode; acc: var HashSet[string]; depth: int = 0) =
  if node == nil or depth > 6: return
  if node.id.len > 0:
    acc.incl node.id
  for p in node.properties:
    collectAllSchemaPaths(p.schema, acc, depth + 1)
  if node.items != nil:
    collectAllSchemaPaths(node.items, acc, depth + 1)
  if node.additionalSchema != nil:
    collectAllSchemaPaths(node.additionalSchema, acc, depth + 1)
  for v in node.variants:
    collectAllSchemaPaths(v, acc, depth + 1)
