# LLM villager controllers

Milestone 6.0 adds an optional external-model decision layer for individual villagers. The deterministic controller remains the default and the game stays fully playable offline. No model request is made unless external AI is explicitly enabled and at least one villager is switched to `llm`.

The model chooses a high-level intention. Existing gameplay systems still validate and execute everything:

```text
world/perception -> observation -> model decision -> validator -> VillagerTasks
-> A* navigation -> harvest/craft/social execution -> result -> next observation
```

The model never receives movement steps, pathfinding output, animation commands, raw voxel arrays or another villager's inventory. It cannot write game state directly.

## Components

| Path | Responsibility |
| --- | --- |
| `godot/scripts/llm/llm_config.gd` | Provider/model/budget configuration and credential lookup |
| `godot/scripts/llm/llm_provider.gd` | Shared OpenAI-compatible request, response, error and redaction logic |
| `godot/scripts/llm/groq_provider.gd`, `nvidia_provider.gd`, `gemini_provider.gd` | Provider endpoints and credential variables |
| `godot/scripts/llm/mock_provider.gd` | Deterministic scripted decisions, malformed output, errors and delays |
| `godot/scripts/llm/llm_http_client.gd` | Non-blocking `HTTPRequest` transport with timeouts |
| `godot/scripts/llm/llm_scheduler.gd` | Concurrency, request-per-minute, token-per-minute and session budgets |
| `godot/scripts/llm/llm_observation_builder.gd` | Bounded semantic observation and resource memory |
| `godot/scripts/llm/villager_personality.gd` | Short identities and personalities for `vlg_1`–`vlg_8` |
| `godot/scripts/llm/llm_prompts.gd` | Shared controller rules and the advertised action catalogue |
| `godot/scripts/llm/llm_decision.gd` | Strict JSON validation and mapping to existing task requests |
| `godot/scripts/llm/llm_service.gd` | Request lifecycle, retries, stale-response rejection, inspector state |
| `godot/scripts/llm/llm_villager_controller.gd` | Per-villager controller, speech gating and deterministic fallback |
| `godot/scripts/ui/pause_menu.gd` | Pause → AI settings page |
| `godot/scripts/dev/dev_console.gd` | `npc_controller`, `npc_llm_info`, `npc_llm_pause`, `npc_llm_resume`, `npc_llm_stats` |

`NpcManager` owns one `LlmVillagerService`. `SocialPipeline` passes delivered speech to any controller exposing `on_perception_event`, so the existing hearing radius, inbox de-duplication and directed-speech metadata remain authoritative.

## Providers

Both providers share the OpenAI-compatible `/chat/completions` shape.

| Provider | Base URL | Credential |
| --- | --- | --- |
| Groq | `https://api.groq.com/openai/v1` | `GROQ_API_KEY` |
| NVIDIA NIM | `https://integrate.api.nvidia.com/v1` | `NVIDIA_API_KEY` |
| Gemini | `https://generativelanguage.googleapis.com/v1beta/openai/` | `GEMINI_API_KEY` |
| Mock | none (no HTTP) | none needed |

The model identifier is configurable and is never hardcoded. Groq and NVIDIA do not assume JSON mode/structured output; the prompt asks for one compact JSON object and the parser tolerates code fences. Gemini uses the same OpenAI-compatible endpoint shape and sets `response_format: {"type": "json_object"}`; the shared request builder adds the Gemini key from `GEMINI_API_KEY`. Provider usage is recorded when returned; otherwise local estimates are clearly labelled.

## Supplying credentials

Use environment variables. Do not place keys in tracked files, world saves or screenshots.

### Windows (PowerShell, current session)

```powershell
$env:GROQ_API_KEY = "..."
$env:NVIDIA_API_KEY = "..."
```

For a persistent user variable, use System Properties → Environment Variables, then restart the game.

### Linux (bash)

```bash
export GROQ_API_KEY="..."
export NVIDIA_API_KEY="..."
```

Add the export to your shell profile only if you accept that local shell history/configuration exposure.

### Per-user fallback file

The game also reads `user://llm.cfg`, which is outside the repository and is not a tracked file:

```ini
[llm]
GROQ_API_KEY="..."
NVIDIA_API_KEY="..."
GEMINI_API_KEY="..."
```

Typical locations are the Godot `user://` directory for the project on each platform. Never commit this file. The AI settings page shows only `key found` / `not set`.

Credentials are attached only to the outbound request headers. They are not copied into `GameSettings`, observations, inspector history, console output, saves or diagnostics.

## Configuration

Pause → **AI settings** exposes:

- global external-AI enable/disable;
- provider selection;
- model identifier;
- credential availability without the secret;
- per-villager `LLM` or deterministic selection;
- maximum output tokens;
- requests per minute;
- tokens per minute;
- optional session token budget.

The page uses a bounded scroll area and fits 1280 × 720. Machine preferences persist in `user://settings.cfg`. Controller assignments are session-only: loading a save returns every villager to the deterministic controller and starts no requests.

## Gemini gameplay setup

1. Set `GEMINI_API_KEY` in the environment before launching, or add it to
   `user://llm.cfg` under `[llm]`. Never enter it into the game console or a
   tracked settings file.
2. Pause the game, open **AI settings**, choose **Gemini**, enter the model ID
   available to your account, and enable external AI. The game does not select
   a model for you.
3. Switch each villager separately with `npc_controller vlg_1 llm`,
   `npc_controller vlg_2 llm`, and `npc_controller vlg_3 llm`.
4. Check `npc_llm_info vlg_1` for request status, last decision, validation,
   outcome and token usage; `npc_llm_stats` shows shared request and token
   budgets, failures and rate-limit event count. Usage marked as an estimate
   means the provider omitted it.
5. For authentication errors, verify the key name and restart the game after
   changing an environment variable. A model/endpoint error means the entered
   model ID is unavailable or unsupported. A rate-limit error appears in the
   per-villager status; retries are bounded and respect a numeric `Retry-After`
   header when present. Empty, malformed, truncated or safety-blocked responses
   are rejected and use deterministic fallback.
6. Use `npc_controller ID local` to return one villager to deterministic
   behavior. Pause/resume new external requests with `npc_llm_pause` and
   `npc_llm_resume`; pause world simulation separately with the game's explicit
   simulation-pause control. External requests remain opt-in and are never
   issued by the automated test suite.

Gemini uses Google's OpenAI-compatible
`/v1beta/openai/chat/completions` endpoint and bearer API key. This adapter
requests JSON object output, then applies the local action parser and task
executor. Google documents `json_object` for this endpoint and also documents
`json_schema`; this client uses JSON mode to keep its request envelope small,
then relies on strict local validation for allowed actions and arguments. Live
inference remains unverified until a user-supplied key is tested. See
[Google's OpenAI compatibility guide](https://ai.google.dev/gemini-api/docs/openai).

Defaults:

| Limit | Default |
| --- | --- |
| Minimum decision interval | 15 real seconds per villager |
| Target observation input | about 800–1,200 tokens |
| Maximum output | 256 tokens |
| Concurrent requests | 1 globally |
| Recent decision/outcome history | 5 |
| Request timeout | 30 seconds |
| Requests per minute | 12 |
| Tokens per minute | 12,000 |
| Session token budget | 0 (unlimited) |

Input is estimated at roughly four characters per token before dispatch, and reserved output is charged too. Provider-reported usage replaces estimates when available.

## Actions

Only implemented actions are advertised:

| Action | Arguments |
| --- | --- |
| `gather` | `resource`: `wood`, `stone` or `food`; `quantity`: 1–8 |
| `craft` | `recipe`: an existing recipe; `quantity`: 1–4 batches |
| `move` | `destination`: three world-cell integers |
| `drop_item` | `item_id`, `count` (one carried stack), optional `reason`; LLM initiation only |
| `eat`, `drink`, `rest` | none |
| `speak` | `text`; optional `target` actor id |
| `inspect` | optional `target` (local observation only) |
| `wait`, `continue` | none |

Optional `intent` is short text. Optional `reply` is one short spoken line. The controller may speak the reply and then submit the validated task through `VillagerTasks`.

`VillagerTasks` re-checks reachability, tools, inventory, recipes, quantities, resources and timeouts. A rejected action is reported back and appears in the next observation. Stale or invalid output never changes the world.

## Perception

Observations include the actor's own identity, time of day, needs, current activity/progress, own inventory/equipment, nearby villagers, surface-visible resources within eight blocks, bounded remembered resource locations, nearby beds, relevant perceived speech, initial speech events, recent outcomes and objectives.

Restrictions and limitations:

- surface scan only; underground/hidden resources are not revealed;
- other villagers' inventories are never included;
- speech comes only from the actor's `PerceptionInbox`, which already enforces the eight-block hearing radius;
- distant villagers are omitted;
- sight and hearing use distance, without wall occlusion, matching the existing social system;
- observations are bounded and optional sections are dropped before reaching the input budget.

The controller stores at most eight remembered resource locations and five recent decision/outcome entries per villager. Memory is session state and is not saved.

## Scheduling and fallback

Requests are event-driven: first idle, task completion/failure, directed speech, meaningful blocking, and at most one idle reconsideration per configured interval. There is no per-frame or per-waypoint request.

The scheduler enforces one in-flight request globally, per-minute request/token budgets, optional session budget and bounded retries with backoff for transient 429/5xx/network failures. Invalid credentials, unknown models and exhausted quotas are not retried continuously. Obsolete requests are dropped while busy; only one pending request per villager is tracked.

If a request fails, times out or returns invalid output, the villager continues with deterministic behavior. Critical survival maintenance remains authoritative. A directed player chat request may replace ordinary work, but never a maintenance task. Switching a villager back to deterministic control discards pending responses via a generation check.

Pending requests are handled safely across pause/resume (decisions are applied on an unpaused tick), controller switching, actor removal, world regeneration, save loading, returning to the menu and shutdown. Responses are rejected when the controller generation, actor registration or world identity no longer matches.

## Console and inspector

```text
npc_controller vlg_1 llm
npc_controller vlg_1 local
npc_llm_info vlg_1
npc_llm_pause
npc_llm_resume
npc_llm_stats
```

`npc_llm_info` shows provider/model, credential availability, controller status, queue state, latest observation, latest decision, validation, execution, latency, estimated and reported token usage, provider errors and fallback status. Hidden reasoning is neither requested nor displayed. Diagnostic histories are bounded and contain no credentials or authorization headers.

## Manual first live test

1. Launch the game and create or load a world.
2. Set `GROQ_API_KEY` (or `NVIDIA_API_KEY`) in the environment before launching.
3. Pause → AI settings. Enable external AI, choose the provider, enter a model identifier available to your account, and confirm `key found`.
4. Enable `Ada (vlg_1)` in the villager list. Other villagers remain deterministic.
5. Resume and observe Ada. She should periodically decide between safe activities, navigate and perform real work. Use backtick → `npc_llm_info vlg_1` to inspect the latest observation/decision and latency.
6. Press **T** and send `Ada, could you gather some wood before nightfall?` from within eight blocks. Ada should hear it, optionally reply, and may perform the request. Check `npc_llm_stats` for request/token use.
7. Pause → AI settings and disable Ada, or run `npc_controller vlg_1 local`, to return her to the deterministic controller. Disable global AI with `npc_llm_pause` to stop all new requests.

For NVIDIA NIM, choose `NVIDIA` and an appropriate model identifier instead; the same steps apply.

## Verification

Mock-provider checks are the automated baseline:

```text
godot --headless --path godot --script res://tests/run_llm.gd
godot --headless --path godot --script res://tests/run_tests.gd
godot --path godot --resolution 1280x720 --windowed --script res://tests/run_tests.gd
```

The focused suite covers provider configuration and redaction, observation restrictions, personalities, valid/invalid decisions, scheduling/token budgets, mock errors/delays, controller switching, stale responses, speech gating, save/load and offline fallback. The scene test drives Ada through real navigation, harvesting and inventory updates, then a real T-key chat response followed by a completed gather task.

These tests do not consume real API credits. Live Groq/NVIDIA compatibility is **not** demonstrated by the automated suite; it must be confirmed manually with the steps above.

## Known limitations

- Live API compatibility is unverified until a developer runs the manual test.
- Token counts are estimates unless the provider returns usage.
- Observations use surface resource scanning and distance-based perception; there is no field-of-view cone or wall occlusion for sight/hearing.
- Controller assignment is intentionally session-only and is not saved.
- One request is in flight globally; other villagers wait in their own controller logic.
- Streaming responses, multimodal input, vector memory and long-term multi-agent planning are out of scope.
