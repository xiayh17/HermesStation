# Hermes Multi-AI Configuration Strategy

## Status

Draft

## Date

2026-04-22

## Owner

HermesStation

## Summary

Hermes supports more than one kind of "multi-AI" setup, but those layers solve different problems.

The most important distinction is:

- **multi-agent orchestration** is about splitting work across independent Hermes profiles or delegated child agents
- **multi-model routing** is about deciding which model should handle the main turn, side tasks, or failure recovery

The linked ResearchWang article is primarily about the first category: using `Profiles` to turn one Hermes installation into a team of long-lived, specialized agents.

For HermesStation, that article is useful, but it should not be interpreted as the full multi-AI story. The app should represent Hermes multi-AI configuration as a layered system with three operational levels:

1. **Per-profile primary model selection**
2. **Primary-model failover**
3. **Auxiliary-task model routing**

These three levels are all real in current Hermes upstream and together form the practical configuration strategy users actually need.

## Context

ResearchWang's article frames Hermes team operation around two mechanisms:

- `delegate_task` for temporary parent-child task delegation inside one conversation
- `Profiles` for independent, long-lived agents with isolated config, memory, sessions, identity, and gateways

That framing is correct and valuable, especially for HermesStation, because HermesStation is already profile-aware and gateway-aware.

However, the article mostly treats "multi-AI" as "many agents with different roles". In practice, Hermes upstream already exposes several additional routing layers that materially affect product behavior:

- `model.provider` + `model.model` per profile
- `fallback_model` for automatic backup provider/model switching
- `auxiliary.*` for side-task specific model routing
- `custom_providers` for naming local, remote, or proxy endpoints
- `provider_routing` for OpenRouter-side ordering and cost/latency preferences

Relevant upstream references in the local Hermes checkout:

- `website/docs/user-guide/profiles.md`
- `website/docs/integrations/providers.md`
- `website/docs/user-guide/features/fallback-providers.md`
- `hermes_cli/config.py`

## Problem Statement

If HermesStation only models "multi-AI" as "many profiles", it will miss the parts that users actually need for production operation:

- assigning the right primary model to each role
- ensuring the agent survives provider outages or rate limits
- sending cheap side tasks to faster or lower-cost models
- expressing local and remote endpoint topologies clearly

That creates a product gap where the user can see many agents, but still cannot understand:

- which model each agent is really using
- which tasks are intentionally offloaded to cheaper models
- whether a given profile has backup capacity when the main provider fails
- whether the current setup is optimized for quality, cost, latency, or reliability

## Recommendation

HermesStation should treat Hermes multi-AI configuration as a **layered operating model**, not a single feature.

### Layer 1: Multi-Profile Teams

This is the article's main contribution and should remain the primary framing for role specialization.

Each profile is an independent agent with its own:

- `config.yaml`
- `.env`
- `SOUL.md`
- memories
- sessions
- skills
- gateway runtime

This is the correct abstraction for:

- `master` or orchestrator agents
- coding agents
- research agents
- writing or content agents
- operations or automation agents

Recommended example team:

- `master` — orchestration and global routing
- `coder` — implementation and debugging
- `researcher` — search, synthesis, and evidence gathering
- `writer` — drafting, editing, and publishing workflows

Representative profile creation flow:

```bash
hermes profile create master --clone
hermes profile create coder --clone
hermes profile create researcher --clone
hermes profile create writer --clone
```

### Layer 2: Per-Profile Primary Model

Every profile should be able to carry its own main provider/model pair.

This is the most important practical interpretation of "each Agent has its own model" from the article.

Representative examples:

```bash
master config set model.provider openrouter
master config set model.model anthropic/claude-sonnet-4

coder config set model.provider anthropic
coder config set model.model claude-sonnet-4

researcher config set model.provider openrouter
researcher config set model.model google/gemini-2.5-pro

writer config set model.provider openai-codex
writer config set model.model gpt-5.3-codex
```

Design implication for HermesStation:

- profile cards should display the effective primary provider and model
- the app should make profile-to-model specialization legible at a glance
- profile switching should feel like switching between role-specific AI workers, not just config folders

### Layer 3: Fallback Model

Profiles should optionally define a backup provider/model pair via `fallback_model`.

This is distinct from role specialization. It is about resilience.

Example:

```yaml
fallback_model:
  provider: openrouter
  model: anthropic/claude-sonnet-4
```

This layer matters because a profile that looks healthy in steady state may still fail operationally if its only provider is rate-limited or down.

Design implication for HermesStation:

- show whether fallback is configured per profile
- distinguish "no fallback" from "fallback configured but unresolved"
- surface fallback as a reliability setting, not as another primary model

### Layer 4: Auxiliary Task Routing

Hermes can use different models for side tasks such as:

- `auxiliary.vision`
- `auxiliary.web_extract`
- `auxiliary.compression`
- `auxiliary.approval`
- `auxiliary.session_search`
- `auxiliary.skills_hub`
- `auxiliary.mcp`
- `auxiliary.flush_memories`

This is where users can get the biggest quality/cost win without changing the profile's main personality model.

Example:

```yaml
auxiliary:
  web_extract:
    provider: openrouter
    model: google/gemini-2.5-flash
  compression:
    provider: openrouter
    model: google/gemini-2.5-flash
  approval:
    provider: openrouter
    model: google/gemini-2.5-flash
```

Recommended operating pattern:

- keep the profile's main model strong and aligned to the role
- route repetitive or low-stakes side tasks to a cheaper/faster model
- make auxiliary routing explicit when optimizing for cost or latency

Design implication for HermesStation:

- do not collapse auxiliary routing into the same UI as the primary profile model
- present these as task-level routing policies
- highlight when side tasks are inheriting `auto` versus using explicit models

### Layer 5: Named Custom Providers

For advanced users, HermesStation should treat local and remote endpoints as infrastructure assets that can be named and reused.

Example:

```yaml
custom_providers:
  - name: local
    base_url: http://localhost:11434/v1
  - name: work
    base_url: https://gpu-server.internal/v1
    api_key: your-key
```

This layer is essential for:

- local Ollama or vLLM
- company GPU clusters
- LiteLLM or other routing proxies
- privacy-sensitive deployments

Design implication for HermesStation:

- show named endpoints as reusable infrastructure, not as opaque strings
- expose whether a profile is on a first-class provider or a custom endpoint
- eventually allow endpoint health checks and context-length inspection

## Product Framing for HermesStation

HermesStation should describe multi-AI setup using the following mental model:

### 1. Team topology

Which profiles exist, what roles they serve, and which platforms they are bound to.

### 2. Primary intelligence assignment

Which main provider/model each profile uses.

### 3. Reliability policy

Whether fallback is configured and whether it resolves correctly.

### 4. Side-task offloading

Whether auxiliary tasks are on `auto` or intentionally assigned to dedicated cheap/fast models.

### 5. Infrastructure surface

Whether profiles rely on first-class cloud providers, local models, proxy routers, or custom hosted endpoints.

This framing is stronger than simply saying "Hermes supports multiple agents" because it explains the actual operating choices the user is making.

## UX Recommendations

### Profile List / Overview

Each profile row or card should eventually show:

- profile name
- role or SOUL identity summary
- primary provider/model
- fallback configured yes/no
- auxiliary overrides count
- gateway platforms bound
- runtime status

### Profile Detail

The detail surface should separate:

- **Primary model**
- **Fallback model**
- **Auxiliary routing**
- **Custom endpoint usage**

These should not be merged into one generic "Model" pane because they answer different operational questions.

### Readiness Language

HermesStation should eventually classify profiles with language like:

- `Role-specialized only`
- `Role-specialized + resilient`
- `Role-specialized + cost-optimized`
- `Production-ready multi-AI profile`

That gives the user a better summary than a raw dump of config keys.

## Concrete Default Strategy

If HermesStation needs an opinionated default recipe, the best initial recommendation is:

- create 3-4 profiles by role
- assign a strong main model to each profile
- configure fallback on important profiles
- route web extraction, compression, and approval to a cheap fast model

Representative recipe:

- `master`: strong orchestration model
- `coder`: strongest coding-capable model available
- `researcher`: search-friendly synthesis model
- `writer`: drafting-oriented model
- all profiles: cheap flash-class auxiliary model for side tasks

This gives users the biggest real-world benefit with the least cognitive overhead.

## Non-Goals

- Re-explaining all Hermes CLI basics already covered in upstream docs
- Treating `delegate_task` as a replacement for profile-based team design
- Modeling every provider-specific nuance in v1 UI
- Forcing users into a single canonical team layout

## Next Steps

1. Add a multi-AI section to HermesStation's profile data model so the app can compute:
   - effective primary model
   - fallback presence
   - auxiliary override count
   - custom provider usage
2. Update profile overview UI to expose those fields directly.
3. Add a guided recipe surface for the recommended `master/coder/researcher/writer` layout.
4. Add diagnostics that validate fallback and auxiliary routing resolution, not just main model presence.
5. Treat ResearchWang's article as the source for team topology framing, but treat upstream Hermes provider docs as the source of truth for multi-model configuration semantics.
