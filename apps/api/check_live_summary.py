"""Run one short summary through a locally running live-provider Nexus API."""

import argparse
import sys

import httpx


def ask(client: httpx.Client, messages: list[dict[str, str]]) -> dict[str, str]:
    response = client.post("/chat", json={"messages": messages})
    response.raise_for_status()
    reply = response.json()
    if reply["role"] != "assistant" or not isinstance(reply["content"], str) or not reply["content"].strip():
        raise ValueError("Invalid assistant reply")
    return {"role": "assistant", "content": reply["content"]}


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--follow-up", action="store_true", help="Make a second model call to draft an email from the summary.")
    args = parser.parse_args()
    prompt = (
        "Summarize the text in three concise bullet points. Preserve names, decisions, and deadlines.\n\n"
        "Mira will finish the Android demo by Friday. The team chose local chat history. "
        "Sam will test the web build on Monday."
    )
    try:
        with httpx.Client(base_url="http://127.0.0.1:8000", timeout=35, trust_env=False) as client:
            health = client.get("/health")
            health.raise_for_status()
            if health.json()["provider"] not in {"openai", "gemini"}:
                print("The API is in mock mode. Select gemini or openai and restart FastAPI.", file=sys.stderr)
                return 1
            messages = [{"role": "user", "content": prompt}]
            reply = ask(client, messages)
            print(reply["content"])
            if args.follow_up:
                messages.extend([reply, {"role": "user", "content": "Turn those decisions into a concise follow-up email."}])
                print("\nFollow-up email\n")
                print(ask(client, messages)["content"])
            return 0
    except httpx.HTTPStatusError as error:
        print(f"Nexus returned HTTP {error.response.status_code}: {error.response.text[:400]}", file=sys.stderr)
    except httpx.RequestError:
        print("Could not reach the local API within the timeout. Check the FastAPI terminal.", file=sys.stderr)
    except (KeyError, TypeError, ValueError):
        print("The local server returned an unexpected response. Check the API and port.", file=sys.stderr)
    return 1


if __name__ == "__main__":
    sys.exit(main())
