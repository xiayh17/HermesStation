- [ ] Continue strengthening profile semantics in the UI so the switcher feels like choosing an isolated Hermes runtime, not just a display name.
  Show per-profile scope summaries directly in switch menus/cards.
  Consider surfacing provider/model/gateway status alongside `-p <profile-id>`.

- [ ] Prepare upstream Hermes backend PR for stale `active_agents` reporting.
  Tracking doc: `docs/plans/2026-04-18-hermes-upstream-runtime-status-pr.md`
  Goal: make `gateway_state.json.active_agents` refresh on `_running_agents` mutations so HermesStation can stop relying on fallback estimation.

## Multi-AI Control Plane

- [ ] Commit the current multi-AI control plane increment.
  Includes editable `fallback_model`, editable `auxiliary.*.provider/model`, route validation, custom provider endpoint probing, Capability Home summary, and the recommended team recipe checklist.

- [x] Add a safe guide for creating missing recommended role profiles.
  Target recipe: `master`, `coder`, `researcher`, and `writer`, each with clear profile scope, primary model assignment, and optional fallback.

- [x] Add route repair actions for validation failures.
  Examples: import missing provider into saved API directory, add a model entry to an existing provider, or open the relevant config file when a provider is only known through raw Hermes config.

- [x] Cache endpoint check results in profile summary state.
  Avoid requiring users to rerun route checks every time they revisit Capability Home or Model Routing.

- [x] Expand auxiliary route recommendations.
  Prefer cheap/fast explicit models for `web_extract`, `compression`, and `approval`; explain when `main` or `auto` is still the right choice.

- [x] Promote fallback/model health diagnostics into Capability Home.
  Surface partial fallback, missing API keys, unreachable custom endpoints, and model catalog mismatches as first-class readiness gaps.
