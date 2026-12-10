import repro_project_dsl
import repro_dsl_stdlib/foreign_env

package isonimdocsEnvironment:
  # The sibling checkouts this repository compiles against. Nothing in this
  # recipe builds them: `just` runs `nim c` / `nim js` inside the flake dev
  # shell, and the `config.nims` files put the siblings' sources on Nim's
  # `--path` by relative location (`../isonim/src` and the chronicles /
  # serialization trees vendored under it, `../nim-everywhere/src`,
  # `../nim-faststreams`, `../nim-stew`; `site/config.nims` adds
  # `codetracer-design-system/nim`, and the site and its design editor read
  # that repository's DTCG token files; `site/design/config.nims` adds the
  # isonim editor's streaming-preview import chain: `isonim-render-serve/src`,
  # `nim-acp/src`, `nim-agent-harbor/src` and `nim-agents/src`). CI clones
  # each one beside the checkout (.github/sibling-repos) through
  # metacraft-github-actions' clone-siblings, which takes the revision from
  # the committed repro.lock and refuses a sibling the lock does not pin.
  #
  # repro.lock records only the dependencies this file declares, so each
  # sibling is named here. They are `pinned:`, not `uses:`: no edge of this
  # recipe reads them, so each needs one pin in the lock and nothing more.
  # `uses:` would compile each sibling's recipe and copy its own dependency
  # closure into this lock.
  #
  # tests/test_config_siblings_are_pinned.sh (`just test-siblings`) reads
  # Nim's search path from every config.nims and fails on a sibling missing
  # here, from repro.lock or from .github/sibling-repos.
  pinned:
    "isonim"
    "nim-everywhere"
    "nim-faststreams"
    "nim-stew"
    "codetracer-design-system"
    "isonim-render-serve"
    "nim-acp"
    "nim-agent-harbor"
    "nim-agents"

  devEnv:
    useFlakeDevShell()
