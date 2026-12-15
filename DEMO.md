# 5-Minute Portfolio Demo Script

1. **Start Backend (Mock Mode) & Web Client (0:00–0:45)**
   - Terminal 1: `cd apps/api` -> `..\..\.venv\Scripts\python.exe -m uvicorn main:app --host 127.0.0.1 --port 8000`
   - Terminal 2: `cd apps/client` -> `flutter run -d chrome --web-hostname localhost --web-port 5173`
   - Point out the **Mock mode** badge: the entire platform runs deterministically without paid API keys.

2. **Workflow Studio & Visual Graph Execution (0:45–1:45)**
   - Choose **Run a demo** on Home. The six-step Code Review Agent runs a deterministic simulation. Short runs replay automatically unless reduced motion is enabled.
   - Follow the moving marker and the inspector. Use **Pause replay**, drag the event slider, or cycle the speed between 1x, 2x and 0.5x. **Replay run** reads the recorded events locally.
   - Choose **saved / Compare** in the playback bar. Show the repeated TODO line in the input and the single copy in the output. Close the comparison and resume playback.
   - Explain that **Step text** estimates the size of the current text at four characters per token. Savings are local reductions at optimizer steps. Model totals include input and output and separate simulated, estimated and provider-reported counts. Replaying or reusing recorded steps adds no new model usage.

3. **Agent Playground, Workflows & Chat UX (1:45–2:45)**
   - Switch to **Playground**, select **Summarize Text**, send a note, and demonstrate **Copy message**, **Regenerate**, **Edit & resend**, and conversation search.

4. **Controlled Coding Agent & Human Approval (2:45–3:45)**
   - Open **Coding Agent** from the sidebar.
   - Select **Software Dev**, toggle **Require approval before AI call**, paste a short Python function, and click **Run Agent**.
   - Show the deterministic tool steps (`analyze_code_metrics`, `extract_symbols`) completing before pausing at `awaiting_approval`, then click **Approve & Continue** to finish with **Self-Review**.

5. **Usage Analytics, Settings & CodeAtlas (3:45–5:00)**
   - Open **Usage & Tokens** to show real persisted request counts, input/output tokens, **Tokens Saved**, daily budget progress, and UTC reset countdown.
   - Open **Settings** to switch between **Light/Dark** theme and **Fast / Balanced / Deep** optimization modes.
   - Open **CodeAtlas** to run deterministic static analysis (`verified_static_analysis`) and highlight the explicit consent gate before external AI Q&A.
