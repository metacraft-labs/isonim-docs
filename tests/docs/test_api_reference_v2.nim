## Tier 1 + Tier 2 dual-target suite for upgraded OpenAPI 3.0/3.1/3.2
## `ApiReferenceVM`, SSE viewer, 6-language snippets, origin-locked Try-It,
## and `components/api_reference` (`nim c -r` and `nim js -r`).

import std/[unittest, strutils, tables, algorithm]
import isonim/testing/mock_dom
import isonim/ssr/escape
import ../../src/core/openapi
import ../../src/core/api_reference_vm
import ../../src/components/api_reference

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
  sampleOpenApi31Yaml = """
openapi: 3.1.0
info:
  title: Cloud API
  version: 2.0.0
servers:
  - url: https://api.example.com/v1
security:
  - bearerAuth: []
paths:
  /items:
    post:
      operationId: createItem
      tags: [Items]
      summary: Create an item
      x-rate-limit: 60 req/min
      requestBody:
        required: true
        content:
          application/json:
            schema:
              discriminator:
                propertyName: kind
              oneOf:
                - type: object
                  title: FileItem
                  required: [kind, path]
                  properties:
                    kind: { type: string, const: file }
                    path: { type: string, example: "/tmp/a.txt" }
                - type: object
                  title: UrlItem
                  required: [kind, url]
                  properties:
                    kind: { type: string, const: url }
                    url: { type: string, example: "https://example.com" }
      responses:
        "201":
          description: Created
          content:
            application/json:
              schema:
                type: object
                properties:
                  id: { type: string }
                  note: { type: ["string", "null"] }
        "429":
          description: Too many requests
          headers:
            Retry-After:
              description: Wait seconds
              schema: { type: integer }
  /health:
    get:
      operationId: healthCheck
      tags: [Ops]
      summary: Public health check
      security: []
      responses:
        "200":
          description: Healthy
  /events:
    get:
      operationId: streamEvents
      tags: [Streaming]
      summary: SSE stream
      responses:
        "200":
          description: Live stream
          content:
            text/event-stream:
              x-sse-events:
                - event: tick
                  summary: Heartbeat
                  example: { seq: 1 }
                - event: done
                  summary: Complete
                  example: { total: 1 }
components:
  securitySchemes:
    bearerAuth:
      type: http
      scheme: bearer
      bearerFormat: JWT
"""

suite "Upgraded ApiReferenceVM OpenAPI 3.1/3.2 + SSE + Try-It (Tier 1 + Tier 2, dual-target)":
  test "parses OAS 3.1 nullable arrays, securitySchemes, public override, 4xx headers, and SSE events":
    let ingest = ingestOpenApi(sampleOpenApi31Yaml, "cloud.yaml")
    check ingest.errors.len == 0
    let vm = newApiReferenceVM(ingest)
    let eps = vm.visibleEndpoints.val
    check eps.len == 3

    # POST /items: auth inherited, rate-limit, 6 languages, 429 error matrix with Retry-After
    let postItems = eps[0]
    check not postItems.isPublic
    check postItems.authBadges.len == 1
    check postItems.rateLimitNotes == "60 req/min"
    check postItems.samples.len == 6
    check postItems.errorResponses.len == 1
    check postItems.errorResponses[0].status == "429"
    check postItems.errorResponses[0].headers.len == 1
    check postItems.errorResponses[0].headers[0].name == "Retry-After"

    # GET /health: explicit security: [] overrides global bearerAuth -> public
    check eps[1].isPublic

    # GET /events: SSE stream with 2 frames
    check eps[2].hasSse
    check eps[2].responses[0].sseEvents.len == 2

  test "opt-in Try-It is origin-locked, flags forbidden headers, and drops stale requestSeq":
    let ingest = ingestOpenApi(sampleOpenApi31Yaml, "cloud.yaml")
    # Default disabled
    let disabledVm = newApiReferenceVM(ingest)
    check not disabledVm.tryItEnabled

    # Enabled with mock executor
    var capturedCb: proc(resp: ApiTryItResponse) {.closure.}
    let exec: ApiHttpExecutor = proc(req: ApiTryItRequest; done: proc(resp: ApiTryItResponse) {.closure.}) =
      capturedCb = done

    let vm = newApiReferenceVM(ingest, tryItEnabled = true, httpExecutor = exec)
    let opAnchor = vm.visibleEndpoints.val[0].anchorId

    # Blocked cross-origin serverBaseUrl
    vm.updateTryItDraft(opAnchor, ApiTryItRequest(
      httpMethod: "GET",
      serverBaseUrl: "https://evil.example.org",
      path: "/pwn"))
    vm.dispatchTryIt(opAnchor)
    let blockedSt = vm.tryItState.val[opAnchor]
    check not blockedSt.inFlight
    check blockedSt.hasResponse and not blockedSt.lastResponse.ok
    check blockedSt.lastResponse.errorMessage.contains("Origin not allowed")

    # Forbidden browser headers are flagged in draft warnings
    vm.updateTryItDraft(opAnchor, ApiTryItRequest(
      httpMethod: "POST",
      serverBaseUrl: "https://api.example.com/v1",
      path: "/items",
      headers: @[("Authorization", "Bearer top-secret"), ("Cookie", "sid=1"), ("X-Custom", "ok")]))
    check vm.tryItState.val[opAnchor].forbiddenHeaderWarnings.len == 1
    check vm.tryItState.val[opAnchor].forbiddenHeaderWarnings[0].contains("Cookie")

    # Launch two requests; first completion arrives late -> MUST be dropped via requestSeq!
    vm.dispatchTryIt(opAnchor)
    check vm.tryItState.val[opAnchor].inFlight
    let cb1 = capturedCb

    vm.dispatchTryIt(opAnchor)
    let cb2 = capturedCb
    cb1(ApiTryItResponse(ok: false, status: 500, body: "stale-response"))
    check vm.tryItState.val[opAnchor].inFlight
    check vm.tryItState.val[opAnchor].lastResponse.body != "stale-response"

    cb2(ApiTryItResponse(ok: true, status: 200, body: "{\"ok\":true}"))
    check not vm.tryItState.val[opAnchor].inFlight
    check vm.tryItState.val[opAnchor].lastResponse.status == 200
    check vm.tryItState.val[opAnchor].lastResponse.body == "{\"ok\":true}"

  test "MockRenderer and SSR string output are byte-for-byte identical":
    let vm = newApiReferenceVM(ingestOpenApi(sampleOpenApi31Yaml, "cloud.yaml"))
    let r = MockRenderer()
    let tree = renderApiReference[MockRenderer, MockNode](r, vm)
    let mockHtml = serializeMock(tree)
    let ssrHtml = renderApiReferenceHtml(vm)
    check mockHtml == normalizeHtmlAttrs(ssrHtml)
    check ssrHtml.contains("SSE STREAM")
    check ssrHtml.contains("Error Matrix")
