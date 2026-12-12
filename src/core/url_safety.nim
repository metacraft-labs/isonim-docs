## isonim-docs Layer 3 — URL scheme sanitization for untrusted documentation
## artifacts (OpenAPI, OpenRPC, MCP, CLI specs, third-party symbol docs).
##
## Pure, dual-target (`nim c` and `nim js`), zero DOM/CSS/OS imports.

import std/strutils

proc safeDocUrl*(raw: string): string =
  ## Validates `raw` against the safe URL scheme allowlist:
  ## allows `http:`, `https:`, `mailto:`, `#` fragments, root-relative `/...`,
  ## and relative paths (no scheme colon before the first `/`, `?`, or `#`).
  ## Rejects `javascript:`, `data:`, `vbscript:`, protocol-relative `//`? Wait:
  ## protocol-relative URLs are safe if needed, or we restrict to explicit safe schemes.
  ## Control characters and whitespace obfuscation (e.g. `java\tscript:`) are stripped
  ## before scheme inspection. Returns "" if rejected.
  let trimmed = raw.strip()
  if trimmed.len == 0:
    return ""
  # Reject ASCII control characters anywhere in the URL.
  for c in trimmed:
    if ord(c) < 0x20 or ord(c) == 0x7f:
      return ""
  if trimmed[0] == '#':
    return trimmed
  if trimmed[0] == '/':
    # Disallow protocol-relative `//evil.com` when validating external/doc links?
    # Keep root-relative `/path`, reject `//` to avoid scheme-relative hijacks.
    if trimmed.len > 1 and trimmed[1] == '/':
      return ""
    return trimmed

  # Check if a scheme appears before the first '/', '?', or '#'.
  var colonIdx = -1
  for i, c in trimmed:
    if c in {'/', '?', '#'}:
      break
    if c == ':':
      colonIdx = i
      break
  if colonIdx < 0:
    # Relative path without scheme (e.g. "guide/intro.html")
    return trimmed

  let scheme = trimmed[0 ..< colonIdx].toLowerAscii()
  if scheme in ["http", "https", "mailto"]:
    return trimmed
  ""
