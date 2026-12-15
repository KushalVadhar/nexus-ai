# Nexus AI

**Build an AI workflow, watch it run, and see where the text changes.**

Nexus AI is a visual workflow editor for the web and Android, built with Flutter, FastAPI and SQLite. It helps answer a practical question when an AI response looks wrong. Did the problem start with the input, the instructions, the model, or the check at the end?

![The code review workflow during playback, with the selected step and its input visible](docs/screenshots/nexus-flow.png)

## Try it in one minute

After [starting the app](#run-locally), choose **Run a demo**. The sample runs locally without an API key.

1. The sample code contains the same TODO comment twice. **Remove repeated lines** keeps one copy.
2. **Review instructions** adds a prompt. The simulated reviewer counts TODO markers and returns a predictable report.
3. **Validate report** checks the result before it reaches **Final report**.
4. Pause the replay or drag the event slider. Open **saved / Compare** to see the text before and after cleanup.

![Optimizer comparison showing the duplicate line removed](docs/screenshots/nexus-impact.png)

A token is a small piece of text a model processes. The step estimate uses about four characters per token. Savings describe a change in text size at the optimizer. Actual billing depends on the model, prompt and response. Nexus labels simulation, estimates and provider measurements separately.

## What you can do

| Task | How Nexus handles it |
| --- | --- |
| Design a workflow | Connect input, optimizer, prompt, model, condition, validation and output steps on a canvas. |
| Debug a result | Inspect recorded inputs and outputs, pause, scrub and replay without sending another model request. |
| Test an alternative | Branch from a checkpoint, replace an output and compare the two recorded runs. |
| Track usage | Inspect token totals and configure server-side usage limits. |
| Chat with an AI | Use the chat workspace with a mock provider or configure Gemini or OpenAI on the server. |

## How it works

Flutter renders the editor and plays back recorded events. FastAPI validates the graph, executes its steps and streams events. SQLite stores workflows, revisions and run history. Each execution references the graph revision it used so later edits leave the original trace intact.

[Architecture](ARCHITECTURE.md) | [Development and tests](DEVELOPMENT.md) | [Demo guide](DEMO.md) | [Security](SECURITY.md)

## Run locally

You'll need Flutter with Dart 3.12 or later, Python 3.11 or later, and Chrome. For Android, install Android Studio, its SDK and an emulator. The development machine has Flutter 3.44.0 and Python 3.14. Run these PowerShell commands from the repository root in two terminals.

**Terminal 1 · API**

```powershell
python -m venv .venv
.\.venv\Scripts\python.exe -m pip install -r apps/api/requirements.txt
Set-Location apps/api
$env:AI_PROVIDER="mock"
..\..\.venv\Scripts\python.exe -m uvicorn main:app --host 127.0.0.1 --port 8000
```

**Terminal 2 · Chrome**

```powershell
Set-Location apps/client
flutter pub get
flutter run -d chrome --web-hostname localhost --web-port 5173
```

Visit the [interactive API docs](http://localhost:8000/docs) to try requests. The fixed web origin also keeps browser history accessible between runs. For a demo that survives stopping and restarting the browser, use a normal browser profile and serve the built client.

```powershell
flutter build web --no-web-resources-cdn
python -m http.server 5173 --bind 127.0.0.1 --directory build/web
```

**Android** · Start an emulator, get its ID with `flutter devices`, and run from `apps/client` (substitute your ID).

```powershell
flutter run -d emulator-5554
```

A debug build for Android defaults to `http://10.0.2.2:8000`. To specify the emulator address explicitly, use `flutter run -d emulator-5554 --dart-define=API_BASE_URL=http://10.0.2.2:8000`. Stop and relaunch after changing a build definition.

**USB phone**. Use the device ID from `flutter devices` in both commands. ADB reverse forwards port 8000 on that phone to the development computer.

```powershell
adb -s DEVICE_ID reverse tcp:8000 tcp:8000
flutter run -d DEVICE_ID --dart-define=API_BASE_URL=http://127.0.0.1:8000
```

**Android connection diagnosis**. The host returned `{"status":"ok","provider":"mock"}`. The original installed debug APK contained the localhost URL and no emulator alias. With no ADB reverse mapping, emulator loopback refused port 8000. The same emulator received HTTP 200 from `http://10.0.2.2:8000/health`. Chrome runs on the development computer, so its localhost reaches FastAPI directly. Android runs inside a separate virtual device with its own localhost. Its special address 10.0.2.2 routes back to the computer.

In a debug run, `flutter logs -d emulator-5554` shows the resolved chat URL, transport errors, timeouts and HTTP statuses. A transport failure means the client could not exchange an HTTP response. An HTTP status means a server answered. The existing debug manifest permits local HTTP; the main manifest grants Internet access. Set an HTTPS API_BASE_URL for a native release. The local browser demo supports loopback HTTP. iOS verification requires macOS and Xcode.

## Configuration

Copy `apps/api/.env.example` to `apps/api/.env` for overrides. Restart FastAPI after changing it.

| Setting | Where | Purpose |
|---|---|---|
| AI_PROVIDER | API | `mock` (default), `gemini`, or `openai` |
| GEMINI_API_KEY | API | Server-side Google AI Studio key for Gemini mode |
| GEMINI_MODEL | API | Defaults to `gemini-3.5-flash-lite` |
| OPENAI_API_KEY | API | Server-side provider key for OpenAI mode |
| OPENAI_MODEL | API | Defaults to `gpt-4o-mini`; choose a Chat Completions model available to your account |
| WEB_ORIGIN | API | Allowed browser origin, default `http://localhost:5173` |
| API_BASE_URL | Flutter build | Public API base address. Android debug defaults to 10.0.2.2:8000, local web to localhost:8000 |

The Gemini and OpenAI adapters call their respective Chat Completions endpoints over HTTPS through HTTPX. This keeps the provider interface small enough to trace in an interview. Authentication uses the server environment. Only the API address belongs in a Flutter build.

## Verify a live summary and follow-up

In `apps/api/.env`, set `AI_PROVIDER=gemini` and add your server key to `GEMINI_API_KEY`, or select `openai` and use `OPENAI_API_KEY`. If a previous PowerShell session set `$env:AI_PROVIDER`, run `Remove-Item Env:AI_PROVIDER -ErrorAction SilentlyContinue` in the API terminal so the file takes effect. Restart the API, then run this from the workspace root in another terminal.

```powershell
.\.venv\Scripts\python.exe apps/api/check_live_summary.py
```

This sends one short request using the configured model and can incur API usage. Read the three bullets and check Mira’s Friday deadline, the local-history decision, and Sam’s Monday test. In mock mode the check exits before sending a chat. To demo the same action from Flutter, choose **Summarize Text**, paste the sample paragraph from the script, and tap Send.

For the two-step demo, append `--follow-up`. This makes a second model call with the original notes, the actual summary and the email request in order. In Flutter, stay in the same conversation after the summary, choose **Draft a Reply**, and enter “Turn those decisions into a follow-up email.” Check that the email preserves both owners, their deadlines and the decision about local history.

## Streaming and Stop

Flutter posts the same conversation payload to `/chat/stream`. FastAPI forwards incremental provider text as newline-delimited JSON: a series of `{"delta":"..."}` records followed by `{"done":true}` or an `error` record. The non-streaming `/chat` route remains available for scripts. Stop aborts that conversation's HTTP request. Text already displayed is saved with a stopped label. Stopping before any text arrives leaves the user turn available for Retry.

## API contract

`GET /health` returns `{"status":"ok","provider":"mock"}` in demo mode. It reports the configured provider without contacting it.

`POST /chat` accepts JSON with 1–20 recent messages, ordered oldest first. Each message contains a user or assistant role and up to 8,000 nonblank characters. The final message must have the user role. Combined content is limited to 32,000 characters. Flutter sends the newest suffix that fits.

```json
{"messages":[{"role":"user","content":"What is a cache?"}]}
```

```json
{"role":"assistant","content":"[Mock demo] Received your message:\nWhat is a cache?"}
```

Validation returns 422. An unavailable provider key returns 503. Provider throttling returns 429, upstream failures return 502, and the server deadline returns 504. The server caps each provider call at 30 seconds and the client waits up to 35 seconds.

## Flutter source map

Under `apps/client/lib`, `main.dart` loads saved history and starts the app. The `app/` directory contains the Material app and theme. Conversation models and workflow templates live in `models/`, chat state in `state/`, and HTTP and local storage in `data/`.

The shell and history navigation live in `ui/`. Its `chat/` directory contains the welcome screen, message list, and composer. `ui/workspace_layout.dart` reads MediaQuery above Scaffold and supplies layout values to these views. Scaffold and SafeArea apply the actual keyboard and system insets.

## Architecture and interview walkthrough

| Milestone and first file | User action and design tradeoff | Interview question and short answer |
|---|---|---|
| Responsive shell · `apps/client/lib/ui/workspace_screen.dart` | Choosing a chat in either navigation layout selects the same workspace object. At standard text size the sidebar appears at 760 usable logical pixels. Larger system text reserves more room for the chat. Unsent drafts are local to the current panel and clear when switching chats. | **How does a resize preserve history?** The workspace lives above the responsive widgets. Resizing rebuilds navigation while keeping the same selection and messages. |
| Chat · `apps/client/lib/state/workspace.dart`, then `data/chat_api.dart` and `apps/api/main.py` | Send appends one user turn, captures its conversation, builds a bounded context and calls the typed endpoint. Retry invokes only the request step. One outstanding request per chat keeps ordering simple. | **What if the user switches chats?** The completion updates the conversation captured at send time. The active chat can change independently. |
| Persistence · `Workspace._changed` and `HistoryStore` | Each change queues a JSON snapshot with stable UUIDs and the selected conversation. Startup restores it before rendering. An unanswered final user turn becomes retryable. Serialized writes preserve ordering, but rewriting the whole history costs more as it grows. | **Why queue writes?** An older, slower save could otherwise finish last and replace newer history. |
| Workflows · `apps/client/lib/models/workflow.dart` | A menu selection changes the input hint and wraps submitted text in a fixed instruction. All three actions use the normal send, retry and save path. Previous conversation context is included. | **How does a workflow differ from a tool-using agent?** Here the user chooses a predefined prompt and the app makes one model call. An agent can choose tools and steps based on intermediate results. |
| Verification · `apps/client/test/widget_test.dart` and `apps/api/test_api.py` | Controlled failures and delayed replies make race conditions repeatable. A real browser demo separately checks transport, origin permissions and storage. | **Why run both?** A scripted delay reliably reproduces switching during a request. Running the built UI catches integration errors that an injected reply cannot expose. |

## Portfolio demo

1. Open the app in a fresh browser profile. Click **New chat**, enter a question and click the send arrow. On web, Enter sends and Shift+Enter inserts a line. On Android, the keyboard Enter key inserts a line.
2. Start a second chat. Switch back to the first and reload the page. The first conversation and both turns should return.
3. In a conversation, open **Workflows** and choose **Explain a Concept**. Enter “cache invalidation” and send. Inspect the expanded instruction in history. Mock mode shows exactly what reached the server.
4. Rename a conversation through its options. Narrow the window and switch conversations through the drawer. Delete the spare chat.
5. For the failure path, stop the API, send a message, restart the API and choose **Retry**. The original user turn should appear once.

## Token Management, Optimization & Analytics

- **Usage & Budget Ledger (`apps/api/usage/`)**: Tracks input, output, and total tokens per request, conversation, workflow, provider, and UTC day in SQLite (`usage.sqlite3`). Distinguishes `provider`-measured, `estimated`, and `simulated` token counts. Enforces configurable application-level daily token budgets (`NEXUS_DAILY_TOKEN_BUDGET`), RPM/RPD limits, concurrency caps, and duplicate submission prevention.
- **Modular Token Optimization (`apps/api/optimizer/`)**: Applies safe whitespace normalization, history deduplication, and context-window trimming while preserving the latest user turn and measuring original vs. optimized tokens, tokens saved, percentage reduction, and latency.
- **Analytics Dashboard**: Open **Tokens** in Workflow Studio or **Usage & Tokens** in the Playground sidebar/drawer to inspect `Today` / `7 days` / `30 days` metrics, daily reset countdown, workflow/provider breakdowns, and configure the application daily token budget.
- **Controlled Coding Agent (`apps/api/agent/` & `apps/client/lib/ui/agent_screen.dart`)**: Bounded Plan → Allowlisted Tools → Solution → Self-Review assistant enforcing `max_steps`, `max_tokens`, `timeout_seconds`, cancellation, and an optional human-approval gate before AI calls.
- **Containerization**: Run the backend locally with `docker compose up --build` (defaults to `AI_PROVIDER=mock` with persistent SQLite volume).

## Verification commands

```powershell
# From apps/client
dart format --output=none --set-exit-if-changed lib test
flutter analyze
flutter test
flutter build web --no-web-resources-cdn
flutter build apk --debug --dart-define=API_BASE_URL=http://10.0.2.2:8000

# From apps/api
..\..\.venv\Scripts\python.exe -m unittest -v
```

## MVP limits

History is device- and browser-origin-local. Clearing app data removes it. Browser tabs each own an in-memory snapshot, so use one tab at a time. Malformed history opens an empty workspace with a notice. Local preferences suit a portfolio-sized history and provide no application-level encryption. Each live mode sends recent context to the provider. Retrying after a lost response can incur another provider call. The API is intended for local development; authentication, per-user quotas and abuse controls are prerequisites for hosting a paid service. Tool execution, file uploads, team accounts, billing and analytics are outside this demo.

## Portfolio screenshots

[Android welcome](docs/screenshots/android-welcome.png) | [Android reply](docs/screenshots/android-reply.png) | [Desktop workspace](docs/screenshots/desktop-chat.png)

The updated debug build sent a chat to 10.0.2.2:8000 from a Pixel 8 Pro emulator with the keyboard open. Enabling airplane mode produced a transport error. After restoring networking, Retry returned HTTP 200 and the conversation contained one user turn for that attempt. Chrome verification covered a 1360 px sidebar and a 390 px drawer, blank-send prevention, workflow selection, and a two-line message sent with Enter.

## Branch and compare a run

Run the code review example, then open Debugger. Select the completed review event. Choose **Continue from here** to reuse the original result, **Edit output and branch** to try a replacement, or **Simulate failure** to fail a downstream step when reached. Keep the words `Mock review` in a replacement for a passing validation. Remove them to see a validation failure and skipped final report.

Compare opens the parent and child automatically. Expand a step to inspect its recorded output, error or usage. The changed count compares status, output and reason. Timing differences alone do not count. Reopen either run in Run history. A branch uses the original saved version even if you subsequently edit the workflow.
