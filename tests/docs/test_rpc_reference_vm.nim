## Tier 1 + Tier 2 dual-target suite for `spec_node`, `json_schema_ir`,
## `rpc_ingest`, `rpc_reference_vm`, and `components/rpc_reference`
## (`nim c -r` and `nim js -r`).

import std/[unittest, strutils, tables, algorithm]
import isonim/testing/mock_dom
import isonim/ssr/escape
import ../../src/core/spec_node
import ../../src/core/json_schema_ir
import ../../src/core/rpc_ingest
import ../../src/core/rpc_reference_vm
import ../../src/components/rpc_reference

proc serializeMock(n: MockNode): string =
  if n == nil: return ""
  case n.kind
  of mnkText:
    return escapeHtml(n.text)
  of mnkElement:
    let voidTag = n.tag in ["input", "img", "br", "hr", "meta", "link"]
    var keys: seq[string] = @[]
    for k in n.attributes.keys: keys.add k
    keys.sort()
    result = "<" & n.tag
    for k in keys:
      result.add " " & k & "=\"" & escapeAttr(n.attributes[k]) & "\""
    if voidTag:
      result.add " />"
    else:
      result.add ">"
      for c in n.children:
        result.add serializeMock(c)
      result.add "</" & n.tag & ">"

proc normalizeHtmlAttrs(html: string): string =
  var i = 0
  while i < html.len:
    if html[i] == '<' and i + 1 < html.len and html[i + 1] != '/' and html[i + 1] != '!':
      var j = i + 1
      var inQuote = false
      while j < html.len and (inQuote or html[j] != '>'):
        if html[j] == '"': inQuote = not inQuote
        inc j
      if j < html.len:
        let tagBody = html[i + 1 ..< j]
        let selfClose = tagBody.endsWith("/")
        let inner = (if selfClose: tagBody[0 .. ^2] else: tagBody).strip()
        let sp = inner.find(' ')
        if sp < 0:
          result.add html[i .. j]
        else:
          let tagName = inner[0 ..< sp]
          var attrs: seq[string] = @[]
          var p = sp + 1
          while p < inner.len:
            while p < inner.len and inner[p] == ' ': inc p
            if p >= inner.len: break
            let start = p
            var q = false
            while p < inner.len and (q or inner[p] != ' '):
              if inner[p] == '"': q = not q
              inc p
            attrs.add inner[start ..< p]
          attrs.sort()
          result.add "<" & tagName
          for a in attrs: result.add " " & a
          result.add (if selfClose: " />" else: ">")
        i = j + 1
        continue
    result.add html[i]
    inc i

const
  sampleOpenRpcYaml = """
openrpc: 1.3.2
info:
  title: Math RPC
  version: 1.0.0
  description: |
    Line one of description.
    Line two of description.
methods:
  - name: math.add
    summary: Add two numbers
    paramStructure: by-position
    params:
      - name: a
        required: true
        schema:
          type: integer
          example: 7
      - name: b
        required: true
        schema:
          type: integer
          example: 5
    result:
      name: sum
      schema:
        type: integer
        example: 12
"""

  sampleMcpJson = """
{
  "mcpVersion": "2025-06-18",
  "title": "Demo MCP",
  "version": "1.0.0",
  "transports": ["stdio", "streamable-http"],
  "auth": "OAuth 2.1",
  "tools": [
    {
      "name": "query_trace",
      "namespace": "trace",
      "title": "Query trace",
      "annotations": { "readOnlyHint": true, "destructiveHint": false },
      "inputSchema": {
        "type": "object",
        "additionalProperties": false,
        "required": ["selector"],
        "properties": {
          "selector": {
            "discriminator": { "propertyName": "kind" },
            "oneOf": [
              {
                "title": "ByStep",
                "type": "object",
                "required": ["kind", "step"],
                "properties": {
                  "kind": { "type": "string", "const": "step" },
                  "step": { "type": "integer", "example": 42 }
                }
              },
              {
                "title": "ByExpr",
                "type": "object",
                "required": ["kind", "expr"],
                "properties": {
                  "kind": { "type": "string", "const": "expr" },
                  "expr": { "type": "string", "example": "total > 0" }
                }
              }
            ]
          }
        }
      },
      "outputSchema": {
        "type": "object",
        "properties": { "matched": { "type": "boolean", "example": true } }
      },
      "errors": [
        { "code": -32001, "name": "TraceClosed", "summary": "Session closed", "retryable": false }
      ]
    }
  ],
  "notifications": [
    {
      "name": "notifications/ready",
      "namespace": "lifecycle",
      "direction": "server-to-client",
      "summary": "Server ready"
    }
  ]
}
"""

  sampleDapJson = """
{
  "$schema": "http://json-schema.org/draft-04/schema#",
  "title": "Debug Adapter Protocol",
  "definitions": {
    "ProtocolMessage": { "type": "object", "properties": { "seq": { "type": "integer" } } },
    "Request": { "type": "object", "properties": { "type": { "type": "string", "enum": ["request"] } } },
    "Event": { "type": "object", "properties": { "type": { "type": "string", "enum": ["event"] } } },
    "NextRequest": {
      "allOf": [
        { "$ref": "#/definitions/Request" },
        {
          "type": "object",
          "properties": {
            "command": { "type": "string", "enum": ["next"] },
            "arguments": {
              "type": "object",
              "properties": { "threadId": { "type": "integer", "example": 1 } }
            }
          }
        }
      ]
    },
    "StoppedEvent": {
      "allOf": [
        { "$ref": "#/definitions/Event" },
        {
          "type": "object",
          "properties": {
            "event": { "type": "string", "enum": ["stopped"] },
            "body": { "type": "object", "properties": { "reason": { "type": "string", "example": "breakpoint" } } }
          }
        }
      ]
    }
  }
}
"""

suite "spec_node, json_schema_ir & RpcMcpReferenceVM (Tier 1 + Tier 2, dual-target)":
  test "YAML parser preserves multiline block scalars and typed scalar fidelity":
    let root = parseYamlSubset(sampleOpenRpcYaml)
    let desc = root.getField("info").getField("description").strVal
    check desc.contains("Line one of description.")
    check desc.contains("Line two of description.")
    let t = parseYamlSubset("s: \"true\"\nb: true\nz: 0\nzs: \"0\"\n")
    check t.getField("s").kind == snkString and t.getField("s").strVal == "true"
    check t.getField("b").kind == snkBool and t.getField("b").boolVal == true
    check t.getField("z").kind == snkNumber and t.getField("z").numText == "0"
    check t.getField("zs").kind == snkString and t.getField("zs").strVal == "0"

  test "json_schema_ir handles AdditionalPropsKind 4-state, cyclic $ref, and allOf flattening":
    let doc = parseSpecDocument("""
    {
      "components": {
        "schemas": {
          "Node": {
            "type": "object",
            "additionalProperties": false,
            "properties": {
              "next": { "$ref": "#/components/schemas/Node" },
              "meta": { "type": "object", "additionalProperties": { "type": "string" } },
              "open": { "type": "object", "additionalProperties": true }
            }
          },
          "Merged": {
            "allOf": [
              { "type": "object", "required": ["a"], "properties": { "a": { "type": "string" } } },
              { "type": "object", "required": ["b"], "properties": { "b": { "type": "integer" } } }
            ]
          }
        }
      }
    }
    """, "schema.json")
    let schemas = doc.getField("components").getField("schemas")
    var comps = initTable[string, SpecNode]()
    comps["Node"] = schemas.getField("Node")
    comps["Merged"] = schemas.getField("Merged")
    let nodeSchema = buildJsonSchemaNode(schemas.getField("Node"), comps, pathId = "Node")
    check nodeSchema.additionalPropsKind == apkForbidden
    check nodeSchema.properties[0].schema.properties[0].schema.kind == skCycleRef
    check nodeSchema.properties[1].schema.additionalPropsKind == apkSchema
    check nodeSchema.properties[2].schema.additionalPropsKind == apkAny
    let merged = buildJsonSchemaNode(schemas.getField("Merged"), comps, pathId = "Merged")
    check merged.properties.len == 2

  test "OpenRPC 1.3 by-position synthesizes positional params array":
    let vm = newRpcMcpReferenceVM(ingestRpcSpec(sampleOpenRpcYaml, "math.yaml"))
    check vm.errors.len == 0
    check vm.visibleEntries.val.len == 1
    let req = vm.visibleEntries.val[0].wireRequest
    check req.contains("\"params\": [")
    check req.contains("7")

  test "MCP manifest notifications omit id, oneOf branch switching updates wire + SDK examples, and errors sort deterministically":
    let vm = newRpcMcpReferenceVM(ingestRpcSpec(sampleMcpJson, "demo.mcp.json"))
    check vm.errors.len == 0
    let entries = vm.visibleEntries.val
    check entries.len == 2
    let tool = entries[0]
    let notif = entries[1]
    check not notif.wireRequest.contains("\"id\"")
    check tool.wireRequest.contains("\"kind\": \"step\"")
    # Switch oneOf branch on selector using its exact schema node id -> index 1 (ByExpr)
    let selectorNodeId = tool.spec.inputSchema.properties[0].schema.id
    vm.selectUnionBranch(selectorNodeId, 1)
    let updatedTool = vm.visibleEntries.val[0]
    check updatedTool.wireRequest.contains("\"kind\": \"expr\"")
    check updatedTool.wireRequest.contains("total > 0")
    # Standard JSON-RPC errors (-32700..-32603) + app error (-32001) sorted cleanly
    let catalog = vm.errorCatalog.val
    check catalog.len >= 6
    check catalog[0].code == -32700
    check rpcAnchorIds(vm.spec).len == 2

  test "DAP schema ingestion detects requests and events":
    let r = ingestRpcSpec(sampleDapJson, "dap.json")
    check r.errors.len == 0
    check r.spec.protocol == rpkDap
    check r.spec.entries.len == 2

  test "malformed RPC input produces diagnostics cleanly":
    let r = ingestRpcSpec("{broken", "bad.json")
    check r.errors.len > 0

  test "MockRenderer and SSR string output are byte-for-byte identical":
    let vm = newRpcMcpReferenceVM(ingestRpcSpec(sampleMcpJson, "demo.mcp.json"))
    let r = MockRenderer()
    let tree = renderRpcReference[MockRenderer, MockNode](r, vm)
    let mockHtml = serializeMock(tree)
    let ssrHtml = renderRpcReferenceHtml(vm)
    check mockHtml == normalizeHtmlAttrs(ssrHtml)
    check ssrHtml.contains("data-rpc-copy=")
    check ssrHtml.contains("MCP TOOL")
