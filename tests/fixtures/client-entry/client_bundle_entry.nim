## A site's client entry, as a consumer writes it (see `src/docs_client.nim`),
## compiled by `tests/docs/test_client_bundle_has_no_source_paths.nim` through
## a real static build.

import ../../../src/docs_client

when isMainModule:
  mountStaticDocsClient()
