## Builds the static sites `tests/docs/test_hydration_over_built_site.nim`
## hydrates the SPA client over -- C-target only.
##
## `nim c -r tests/docs/build_hydration_sites.nim <outDir>` runs the real
## `buildSite` over `tests/fixtures/mini-site/` once per configuration of
## `helpers/hydration_site.nim`, into `<outDir>/<variant>/`. The JS suite
## cannot build a site itself (the build is C-target code), so the
## `Justfile` runs this first and passes the JS suite the directory.

when defined(js):
  {.error: "build_hydration_sites is a C-target program".}

import std/os
import ../../src/build_site
import ./helpers/hydration_site

when isMainModule:
  if paramCount() != 1:
    quit("usage: build_hydration_sites <outDir>", 2)
  let outRoot = paramStr(1)
  for variant in hydrationSiteVariants:
    let outDir = outRoot / variant
    let pages = buildSite(outDir = outDir, cfg = hydrationSiteConfig(variant))
    if pages <= 0:
      quit("build_hydration_sites: the " & variant & " build rendered no pages", 1)
    echo "build_hydration_sites: ", variant, ": ", pages, " pages in ", outDir
