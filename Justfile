# isonim-docs — task entry points (mirrors ../isonim/Justfile's style).
#
# Every recipe assumes the IsoNim dev shell is active (Nim, nimble, just
# all come from there -- there is no global nim). From a clean checkout:
#   nix develop ../isonim -c just ci-docs
#
# Every recipe line below that runs `nim` itself starts with `{{rq}}`
# (runquota.just): the command takes a lease from the host's RunQuota budget
# where RunQuota is installed and runs unchanged where it is not. Keep the
# prefix on any heavy command you add; `just test-runquota-bridge` fails when
# a bridged recipe loses it.

import 'runquota.just'

# Build everything the Reprobuild graph (`repro.nim`) declares except the test
# runs: the test binaries and JS test bundles of `docs-test-c`, `docs-test-js`
# and `docs-smoke`. Reprobuild leases each action from the host's RunQuota
# budget. `tailwind-bootstrap` first, because the graph's JS compiles read
# the Tailwind map it generates in ../isonim.
build: tailwind-bootstrap
    repro build

# Run every test through the Reprobuild graph (`repro test`): every line of
# `docs-test-c`, `docs-test-js` and `docs-smoke` (`repro.nim` reads the three
# recipes, makes edges of each of their lines and refuses to evaluate when it
# cannot model one). Reprobuild leases each action from the host's RunQuota
# budget. `just ci-docs` still runs the three recipes directly, without
# `repro`.
test: tailwind-bootstrap
    repro test

# Run the M0 + M1 + M2 suites on the C target. `repro.nim` turns every command
# line of this recipe into graph edges, so `just test` runs each of them; keep
# each line one command of a shape `repro.nim` models (it names the line it
# cannot).
docs-test-c:
    {{rq}} nim c -r tests/docs/test_nimcache_is_worktree_local.nim
    {{rq}} nim c -r tests/docs/test_bootstrap_vm.nim
    {{rq}} nim c -r tests/docs/test_bootstrap_mock.nim
    {{rq}} nim c -r tests/docs/test_bootstrap_renderroute.nim
    {{rq}} nim c -r tests/docs/test_routes_vm.nim
    {{rq}} nim c -r tests/docs/test_routes_mock.nim
    {{rq}} nim c -r tests/docs/test_routes_renderroute.nim
    {{rq}} nim c -r tests/docs/test_routes_logging.nim
    {{rq}} nim c -r tests/docs/test_content_vm.nim
    {{rq}} nim c -r tests/docs/test_markdown_mock.nim
    {{rq}} nim c -r --out:build/test_content_extensions tests/docs/test_content_extensions.nim
    {{rq}} nim c -r --out:build/test_prose --nimcache:build/nimcache/test_prose tests/docs/test_prose.nim
    {{rq}} nim c -r tests/docs/test_markdown_tabs.nim
    {{rq}} nim c -r tests/docs/test_content_components.nim
    {{rq}} nim c -r tests/docs/test_syntax_highlight.nim
    {{rq}} nim c -r tests/docs/test_code_copy_mock.nim
    {{rq}} nim c -r tests/docs/test_markdown_renderroute.nim
    {{rq}} nim c -r tests/docs/test_image_viewer.nim
    {{rq}} nim c -r tests/docs/test_openapi_ingest.nim
    {{rq}} nim c -r tests/docs/test_api_reference_v2.nim
    {{rq}} nim c -r tests/docs/test_api_reference_renderroute.nim
    {{rq}} nim c -r tests/docs/test_nimdoc_parse.nim
    {{rq}} nim c -r tests/docs/test_symbol_reference_v2.nim
    {{rq}} nim c -r tests/docs/test_symbol_reference_renderroute.nim
    {{rq}} nim c -r tests/docs/test_cli_reference_vm.nim
    {{rq}} nim c -r tests/docs/test_rpc_reference_vm.nim
    {{rq}} nim c -r tests/docs/test_metacraft_theme.nim
    {{rq}} nim c -r tests/docs/test_reference_pages_renderroute.nim
    {{rq}} nim c -r tests/docs/test_content_loader.nim
    {{rq}} nim c -r tests/docs/test_manifest_from_content.nim
    {{rq}} nim c -r tests/docs/test_manifest_from_content_renderroute.nim
    {{rq}} nim c -r tests/docs/test_autoroute_renderroute.nim
    {{rq}} nim c -r tests/docs/test_navigation_vm.nim
    {{rq}} nim c -r tests/docs/test_navigation_mock.nim
    {{rq}} nim c -r tests/docs/test_navigation_renderroute.nim
    {{rq}} nim c -r tests/docs/test_nav_tree_deep.nim
    {{rq}} nim c -r tests/docs/test_references_vm.nim
    {{rq}} nim c -r tests/docs/test_references_renderroute.nim
    {{rq}} nim c -r tests/docs/test_redirects_vm.nim
    {{rq}} nim c -r tests/docs/test_redirects_renderroute.nim
    {{rq}} nim c -r tests/docs/test_docs_graph_integration.nim
    {{rq}} nim c -r tests/docs/test_docs_graph_integration_renderroute.nim
    {{rq}} nim c -r tests/docs/test_authoring_fixtures.nim
    {{rq}} nim c -r tests/docs/test_authoring_fixtures_renderroute.nim
    {{rq}} nim c -r tests/docs/test_search_vm.nim
    {{rq}} nim c -r tests/docs/test_search_mock.nim
    {{rq}} nim c -r tests/docs/test_search_renderroute.nim
    {{rq}} nim c -r tests/docs/test_search_index_artifact.nim
    {{rq}} nim c -r tests/docs/test_theme_vm.nim
    {{rq}} nim c -r tests/docs/test_theme_mock.nim
    {{rq}} nim c -r tests/docs/test_asset_pipeline.nim
    {{rq}} nim c -r tests/docs/test_completeness_vm.nim
    {{rq}} nim c -r tests/docs/test_framework_is_content_agnostic.nim
    {{rq}} nim c -r tests/docs/test_router_vm.nim
    {{rq}} nim c -r tests/docs/test_seo_head.nim
    {{rq}} nim c -r tests/docs/test_component_error_boundary.nim
    {{rq}} nim c -r tests/docs/test_component_extract.nim
    {{rq}} nim c -r tests/docs/test_error_fallback_renderroute.nim
    {{rq}} nim c -r tests/docs/test_tutorial_vm.nim
    {{rq}} nim c -r tests/docs/test_versioning_routes.nim
    {{rq}} nim c -r tests/docs/test_versioning_renderroute.nim
    {{rq}} nim c -r tests/docs/test_i18n.nim
    {{rq}} nim c -r tests/docs/test_i18n_renderroute.nim
    {{rq}} nim c -r tests/docs/test_plugin_hooks.nim
    {{rq}} nim c -r tests/docs/test_dev_server.nim
    {{rq}} nim c -r tests/docs/test_viewport_meta.nim
    {{rq}} nim c -r tests/docs/test_phone_nav_drawer.nim
    {{rq}} nim c -r tests/docs/test_cli.nim
    {{rq}} nim c -r tests/docs/test_cli_serve.nim
    {{rq}} nim c -r tests/docs/test_cli_serve_binary.nim
    {{rq}} nim c -r tests/docs/test_nginx_target.nim
    {{rq}} nim c -r tests/docs/test_server_search.nim
    {{rq}} nim c -r tests/docs/test_server_search_vm.nim
    {{rq}} nim c -r tests/docs/test_csp_analytics.nim
    {{rq}} nim c -r tests/docs/test_script_policy.nim
    {{rq}} nim c -r tests/docs/test_client_script.nim
    {{rq}} nim c -r --out:build/tests/test_static_route_compat --nimcache:build/nimcache/test_static_route_compat tests/docs/test_static_route_compat.nim
    {{rq}} nim c -r tests/docs/test_optional_config_hooks_are_noops_when_unset.nim
    {{rq}} nim c -r tests/docs/test_chrome_hooks_noop_when_unset.nim
    {{rq}} nim c -r tests/docs/test_markdown_emphasis_and_wrapped_lists.nim
    {{rq}} nim c -r tests/docs/test_llms_txt_generation.nim
    {{rq}} nim c -r tests/docs/test_section_labels.nim
    {{rq}} nim c -r tests/docs/test_mounted_root_files.nim
    {{rq}} nim c -r tests/docs/test_base_path.nim
    {{rq}} nim c -r tests/docs/test_mounted_host_links.nim
    {{rq}} nim c -r tests/docs/test_static_not_found_page.nim
    {{rq}} nim c -r tests/docs/test_breadcrumb_section_links.nim
    {{rq}} nim c -r tests/docs/test_relative_link_targets.nim
    {{rq}} nim c -r tests/docs/test_directive_links_vm.nim
    {{rq}} nim c -r tests/docs/test_directive_link_targets.nim
    {{rq}} nim c -r tests/docs/test_linked_content_files.nim
    {{rq}} nim c -r tests/docs/test_trailing_slash_urls.nim
    {{rq}} nim c -r tests/docs/test_trailing_slash_client.nim
    {{rq}} nim c -r tests/docs/host_module_named_ssr/test_render_route_through_scaffold.nim
    {{rq}} nim c -r tests/tokens/test_token_css_emitter.nim
    {{rq}} nim c -r tests/docs/test_no_legacy_apis.nim
    {{rq}} nim c -r tests/test_markdown_ast_compat.nim

# isonim's `ui` DSL unconditionally imports `isonim/dsl/tailwind`, which
# under the JS target hard-requires ../isonim/build/tailwind-styles.json
# at compile time (the C target tolerates it being absent). That file is
# generated by isonim's own Justfile, from the real Tailwind CLI over
# isonim's real source -- not something isonim-docs vendors or fakes.
# A clean checkout has no `../isonim/build/`, so every JS-target compile
# depends on this first. The Reprobuild graph does not run it: `just build`
# and `just test` run it before `repro`, and the graph's JS compiles declare
# the map it writes as an input, so a new map rebuilds them. Its commands are
# isonim's own (`build-tailwind`), so taking a RunQuota lease for them is up to
# isonim's Justfile.
tailwind-bootstrap:
    just --justfile ../isonim/Justfile --working-directory ../isonim build-tailwind

# Run the M0 + M1 + M2 suites on the JS target. `repro.nim` reads this recipe
# too (see `docs-test-c`).
docs-test-js: tailwind-bootstrap
    {{rq}} nim js -r tests/docs/test_bootstrap_vm.nim
    {{rq}} nim js -r tests/docs/test_bootstrap_mock.nim
    {{rq}} nim js -r tests/docs/test_bootstrap_browser_mount.nim
    {{rq}} nim js -r tests/docs/test_routes_vm.nim
    {{rq}} nim js -r tests/docs/test_routes_mock.nim
    {{rq}} nim js -r tests/docs/test_routes_browser_mount.nim
    {{rq}} nim js -r tests/docs/test_manifest_from_content.nim
    {{rq}} nim js -r tests/docs/test_content_vm.nim
    {{rq}} nim js -r tests/docs/test_markdown_mock.nim
    {{rq}} nim js -r --out:build/test_content_extensions.js tests/docs/test_content_extensions.nim
    {{rq}} nim js -r --out:build/test_prose.js --nimcache:build/nimcache/test_prose_js tests/docs/test_prose.nim
    {{rq}} nim js -r tests/docs/test_markdown_tabs.nim
    {{rq}} nim js -r tests/docs/test_content_components.nim
    {{rq}} nim js -r tests/docs/test_syntax_highlight.nim
    {{rq}} nim js -r tests/docs/test_code_copy_mock.nim
    {{rq}} nim js -r tests/docs/test_markdown_browser_mount.nim
    {{rq}} nim js -r tests/docs/test_image_viewer.nim
    {{rq}} nim js -r tests/docs/test_openapi_ingest.nim
    {{rq}} nim js -r tests/docs/test_api_reference_v2.nim
    {{rq}} nim js -r tests/docs/test_nimdoc_parse.nim
    {{rq}} nim js -r tests/docs/test_symbol_reference_v2.nim
    {{rq}} nim js -r tests/docs/test_cli_reference_vm.nim
    {{rq}} nim js -r tests/docs/test_rpc_reference_vm.nim
    {{rq}} nim js -r tests/docs/test_metacraft_theme.nim
    {{rq}} nim js -r tests/docs/test_code_copy_browser_mount.nim
    {{rq}} nim js -r tests/docs/test_navigation_vm.nim
    {{rq}} nim js -r tests/docs/test_navigation_mock.nim
    {{rq}} nim js -r tests/docs/test_nav_tree_deep.nim
    {{rq}} nim js -r tests/docs/test_references_vm.nim
    {{rq}} nim js -r tests/docs/test_redirects_vm.nim
    {{rq}} nim js -r tests/docs/test_docs_graph_integration.nim
    {{rq}} nim js -r tests/docs/test_authoring_fixtures.nim
    {{rq}} nim js -r tests/docs/test_search_vm.nim
    {{rq}} nim js -r tests/docs/test_search_mock.nim
    {{rq}} nim js -r tests/docs/test_search_browser_mount.nim
    {{rq}} nim js -r tests/docs/test_search_shortcuts_browser_mount.nim
    {{rq}} nim js -r tests/docs/test_theme_vm.nim
    {{rq}} nim js -r tests/docs/test_theme_mock.nim
    {{rq}} nim js -r tests/docs/test_completeness_vm.nim
    {{rq}} nim js -r tests/docs/test_framework_is_content_agnostic.nim
    {{rq}} nim js -r tests/docs/test_hydration_browser_mount.nim
    {{rq}} nim js -r tests/docs/test_router_vm.nim
    {{rq}} nim js -r tests/docs/test_soft_nav_browser_mount.nim
    {{rq}} nim js -r tests/docs/test_nav_drawer_browser_mount.nim
    {{rq}} nim js -r tests/docs/test_seo_head.nim
    {{rq}} nim js -r tests/docs/test_component_error_boundary.nim
    {{rq}} nim js -r tests/docs/test_component_extract.nim
    {{rq}} nim js -r tests/docs/test_component_embed_browser_mount.nim
    {{rq}} nim js -r tests/docs/test_tutorial_vm.nim
    {{rq}} nim js -r tests/docs/test_versioning_routes.nim
    {{rq}} nim js -r tests/docs/test_i18n.nim
    {{rq}} nim js -r tests/docs/test_plugin_hooks.nim
    {{rq}} nim js -r tests/docs/test_server_search.nim
    {{rq}} nim js -r tests/docs/test_server_search_vm.nim
    {{rq}} nim js -r tests/docs/test_csp_analytics.nim
    {{rq}} nim js -r tests/docs/test_markdown_emphasis_and_wrapped_lists.nim
    {{rq}} nim js -r tests/docs/test_docs_client_static_mount.nim
    {{rq}} nim js -r tests/docs/test_section_labels.nim
    {{rq}} nim js -r tests/docs/test_breadcrumb_section_links.nim
    {{rq}} nim js -r tests/docs/test_directive_links_vm.nim
    {{rq}} nim js -r tests/docs/test_trailing_slash_client.nim
    # Client navigation under a base path, and the same assertions with none
    # (the negative control): the base path is a compile-time define.
    {{rq}} nim js -r --out:build/test_base_path_client_nav_root.js tests/docs/test_base_path_client_nav.nim
    {{rq}} nim js -r -d:clientNavBase=/docs --out:build/test_base_path_client_nav_docs.js tests/docs/test_base_path_client_nav.nim
    {{rq}} nim js -r --out:build/test_docs_client_base_path_root.js tests/docs/test_docs_client_base_path.nim
    {{rq}} nim js -r -d:clientNavBase=/docs --out:build/test_docs_client_base_path_docs.js tests/docs/test_docs_client_base_path.nim
    # Both clients over the HTML a real static build wrote, with no base path
    # and under /docs with host links: a C program builds the sites (the
    # build is C-target code), then each JS suite parses one of them.
    {{rq}} nim c -r --hints:off -o:build/build_hydration_sites tests/docs/build_hydration_sites.nim build/hydration-sites
    {{rq}} nim js -r -d:hydrationVariant=root --out:build/test_hydration_over_built_site_root.js tests/docs/test_hydration_over_built_site.nim
    {{rq}} nim js -r -d:hydrationVariant=docs --out:build/test_hydration_over_built_site_docs.js tests/docs/test_hydration_over_built_site.nim
    {{rq}} nim js -r -d:hydrationVariant=root --out:build/test_docs_client_over_built_site_root.js tests/docs/test_docs_client_over_built_site.nim
    {{rq}} nim js -r -d:hydrationVariant=docs --out:build/test_docs_client_over_built_site_docs.js tests/docs/test_docs_client_over_built_site.nim
    {{rq}} nim js -r tests/docs/test_client_base_path.nim
    {{rq}} nim js -r tests/test_markdown_ast_compat.nim
    # A C-target program, run here because it compiles a client entry with
    # `nim js`, which needs tailwind-bootstrap (this recipe's dependency).
    {{rq}} nim c -r tests/docs/test_client_bundle_has_no_source_paths.nim

# Run the full dual-target docs test matrix.
docs-test: docs-test-c docs-test-js

# Fast compile-only pass over both Layer-4 shell entry points (SSR +
# browser mount) on their real targets, against the real `content/`
# dir. Doesn't run anything -- it exists to catch "the proof route
# stopped compiling for real" regressions cheaply, without paying for
# the full dual-target test matrix on every save. `check_links` is the
# one exception: it's run for real (M3 deliverable 2's build gate), so a
# broken internal reference in the real content corpus fails this step
# with the offending file:line rather than shipping a dead link. `repro.nim`
# reads this recipe too (see `docs-test-c`).
docs-smoke: tailwind-bootstrap
    {{rq}} nim c --compileOnly --hints:off src/ssr.nim
    {{rq}} nim js --compileOnly --hints:off src/main_web.nim
    {{rq}} nim c --compileOnly --hints:off src/cli.nim
    {{rq}} nim c -r --hints:off src/check_links.nim

# The single entry point a clean checkout uses: full test matrix plus
# the compile smoke, so a green `ci-docs` means both "the suites pass"
# and "the real shells still compile against real content".
ci-docs: docs-test docs-smoke

# --- M4 deliverable 5: production build (SSG) ---
# Statically generate the whole site into ./public via the shared renderRoute
# SSR path (one codebase -> SSG here, SSR via ssr.nim, SPA via main_web.nim).
docs-build: tailwind-bootstrap
    {{rq}} nim c -r --hints:off -o:build/build_site src/build_site.nim

# --- Output stability: built sites are byte-identical to their goldens ---
# `tests/golden/` holds the built output of two fixture sites, committed
# byte for byte (the pre-commit hooks exclude it): `mini-site/` is
# `docs-build`'s own output (./public), and `content-site/` is
# tests/fixtures/content-site/ built by tests/build_golden_sites.nim, a
# fixture that exercises anchors, links, highlighting in every language,
# admonitions, tabs, the content directives and a plugin directive. A
# change that moves code without meaning to change output -- such as moving
# the content libraries into IsoNim -- must leave both identical; a change
# that does mean to change output re-records them on purpose with
# `docs-build-golden-update` and shows the diff in review.
docs-build-golden-check: docs-build
    #!/usr/bin/env bash
    set -euo pipefail
    {{rq}} nim c -r --hints:off -o:build/build_golden_sites tests/build_golden_sites.nim build/golden
    status=0
    for pair in "mini-site public" "content-site build/golden/content-site"; do
      read -r name built <<< "$pair"
      if diff -r -q "tests/golden/$name" "$built"; then
        echo "golden $name: byte-identical"
      else
        echo "golden $name: the build in $built differs (first 80 lines of the diff below)." >&2
        diff -r -u "tests/golden/$name" "$built" | head -n 80 >&2 || true
        status=1
      fi
    done
    if [ "$status" -ne 0 ]; then
      echo "If the change is intended, run: just docs-build-golden-update, and review the diff." >&2
    fi
    exit "$status"

# Re-record the goldens from fresh builds (an intended output change).
docs-build-golden-update: docs-build
    {{rq}} nim c -r --hints:off -o:build/build_golden_sites tests/build_golden_sites.nim build/golden
    rm -rf tests/golden/mini-site tests/golden/content-site
    cp -R public tests/golden/mini-site
    cp -R build/golden/content-site tests/golden/content-site

# --- M11 deliverable 2: dev server ---
# Live-reloading dev server (HTTP + file watcher + websocket live-reload +
# a browser error overlay on build failure) over the checked-in mini-site
# fixture. A real consumer's dev entry constructs a DevServer over its own
# content dir; the CLI's `dev` subcommand (M11 deliverable 3) wraps this.
docs-dev:
    {{rq}} nim c -r --hints:off src/dev_server.nim

# --- M11 deliverable 3: CLI toolchain ---
# The `isonim-docs` binary: init/dev/build/serve subcommands, colored
# output, and flag/.env config overrides. A thin front-end over the same
# buildSite (SSG) and DevServer entry points the other recipes use.
docs-cli *ARGS:
    {{rq}} nim c --hints:off -o:build/isonim-docs src/cli.nim
    ./build/isonim-docs {{ARGS}}

# --- M4 deliverable 4: release gate ---
# A releasable candidate must pass every check with no hidden manual steps:
# full dual-target test suite (clean build + no broken links + search coverage
# + examples compile + SSR render + JS mount parity), the compile smoke, and a
# clean production build, with the fixture builds byte-identical to their goldens.
release-gate: docs-test docs-smoke docs-build docs-build-golden-check
    @echo "RELEASE GATE PASSED: tests green (C+JS), smoke ok, site built to ./public, goldens identical"

# Every sibling a config.nims puts on Nim's search path is declared in
# repro.nim, pinned in repro.lock and cloned by CI (.github/sibling-repos).
test-siblings:
    bash tests/test_config_siblings_are_pinned.sh

# The `{{rq}}` RunQuota bridge of the recipes that still run `nim` directly:
# each takes a lease per heavy command, and the test fails when the prefix is
# stripped (its built-in mutation run). Needs `runquota` with the `run` verb
# and `runquotad` on PATH.
test-runquota-bridge:
    bash tests/test_runquota_bridge.sh --require
    bash tests/test_runquota_bridge.sh --require --mutate-drop-bridge

# Entering the dev shell from another git repository must write nothing there.
# Runs `nix develop`, so it is not part of the in-shell test recipes.
test-dev-shell:
    bash tests/test_dev_shell_writes_nothing_elsewhere.sh

# Optional real build-time renderer/loader diagnostics integration.
test-content-tools:
    nix develop ../isonim#content-tools --command {{rq}} nim c -r --out:build/test_content_math_references tests/docs/test_content_math_references.nim
    nix develop ../isonim#content-tools --command {{rq}} nim c -r --out:build/test_content_math_source tests/docs/test_content_math_source.nim

test-content-source-mutation:
    nix develop ../isonim#content-tools --command python3 tests/test_content_math_source_mutation.py
