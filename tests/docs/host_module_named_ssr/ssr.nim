## A host site's own module named `ssr` -- a fixture for
## `test_render_route_through_scaffold.nim`.
##
## Nim resolves `import ssr` from the importing module's directory first, so
## a host with a module of this name cannot import the framework's `ssr`
## module by name. The test beside this file imports this module as `ssr`,
## exactly like such a host, and must still reach the framework's
## `renderRoute` through `docs_scaffold`.

proc hostServerName*(): string =
  ## Something of the host's own, so the import is used.
  "host ssr"
