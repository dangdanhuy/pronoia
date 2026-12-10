# Pronoia

**A native macOS assistant for live meetings.** Pronoia transcribes both sides of a call as it happens, notices when someone asks you a question and drafts an answer before you need it. Afterward you can ask about any past meeting in plain English.

Built in Swift and SwiftUI, with any of 10 LLM backends (cloud APIs, local models or the CLIs already on your Mac), automatic fallback between them, an on-device Core ML question classifier and an evaluation harness that scores every prompt change.

> **About this repository.** Pronoia is a private project. This repository shows it through a demo, screenshots and a working slice of its core: question detection, the LLM clients and fallback, document search, echo handling, the Core ML training pipeline and the eval cases. The slice builds and has its own tests (`swift test`). The full source is available on request.

https://github.com/user-attachments/assets/f7b35e53-810c-45c0-8be8-1cbb3176df96

![Pronoia answering a question during a meeting](docs/images/meeting-answer.jpg)

---

## What it does

| | |
|---|---|
| **Live transcript** | Hears your microphone (you) and system audio (everyone else) separately and transcribes both live: on device with Apple Speech, or with Deepgram. |
| **Answers questions as they're asked** | Detects when a line is a question aimed at you and streams a short answer: 2–4 key points first, then the details. Answers can start before the speaker has finished. |
| **Reads your screen** | ⌘H captures the screen (a shared slide, a chart, a stack trace) and explains what's on it. |
| **Chat over every meeting** | Ask "what did we decide on Tuesday?" and Chat finds the right meeting, answers from its transcript and links back to it. It can also search the web and read attached files and images. |
| **Reference documents** | Agendas, specs and notes are indexed on device ([BM25](Sources/PronoiaCore/References/BM25.swift)). The relevant passages go into answers. |
| **History** | Every call is saved locally with its transcript, the answers given and a running summary. |
| **Memory** | Learns lasting facts about you (role, projects, preferences) from meetings and chats, shows where each one came from and lets you edit or delete them. |
| **Any model, with fallback** | Groq, OpenAI, OpenRouter, Anthropic, Gemini, Ollama, or the Claude Code, Codex, Gemini and OpenCode CLIs. Each task (fast early answers, screenshots, chat) can use its own model, and if one fails a backup answers. |

## Screenshots

| Screen understanding | Chat with web search |
|---|---|
| ![Explaining a chart on a shared screen](docs/images/screen-answer.jpg) | ![Chat answer with SQL, a table and sources](docs/images/chat-web.jpg) |
| **Chat about a file** | **Recap of a meeting, linked to its transcript** |
| ![Chat answering from an attached roadmap](docs/images/chat-file.jpg) | ![Chat recap with action items](docs/images/chat-recap.jpg) |
| **History** | **Memory** |
| ![History window with transcript and answers](docs/images/history.jpg) | ![Memory settings with learned facts and their sources](docs/images/memory.jpg) |

## How it works

```
 Mic ───────────┐                                   ┌─► Overlay (SwiftUI)
                ├─► 16 kHz PCM ─► STT ─► Transcript ┤
 System audio ──┘   (CoreAudio     (Apple Speech /  │   Question detection
                     process tap)   Deepgram)       │   (rules + Core ML)
                                                    │          │
                    Reference docs (BM25) ──────────┤          ▼
                    Meeting history + Memory ───────┼─► Prompt composer ─► LLM router ─► streamed answer
                    Screenshot (⌘H) ────────────────┘                     (per-task model,
                                                                           error classifier,
                                                                           backup models)
```

- **Audio** ([`EchoGate.swift`](Sources/PronoiaCore/STT/EchoGate.swift)). The microphone is captured with AVAudioEngine and the other side with a CoreAudio process tap, so no virtual audio driver is needed. Both are converted to 16 kHz mono PCM. An echo gate keeps the mic from re-transcribing the speakers.
- **Question detection.** Hand-written rules in [`QuestionExtractor`](Sources/PronoiaCore/Brain/QuestionExtractor.swift) (wh-words, requests without a question mark, who is being addressed, small talk and call logistics) are backed by `NeedsAnswer`, a 1.4 MB Create ML text classifier on BERT embeddings. It was trained on the SwDA, MRDA and DailyDialog dialogue-act corpora (SILICONE benchmark). Lines the rules miss but the model scores ≥ 0.8 are answered too. Training pipeline: [`Models/`](Models/README.md).
- **Early answers** ([`Speculation.swift`](Sources/PronoiaCore/Brain/Speculation.swift)). Once someone has said enough of a real question (7+ words, high confidence, stable for 350 ms), Pronoia starts answering. The early answer is kept only if the finished line matches it.
- **LLM routing and fallback** ([`LLMClient.swift`](Sources/PronoiaCore/LLM/LLMClient.swift), [`Fallback.swift`](Sources/PronoiaCore/LLM/Fallback.swift), [`ErrorClassifier.swift`](Sources/PronoiaCore/LLM/ErrorClassifier.swift)). One streaming interface covers OpenAI-compatible, Anthropic and Gemini APIs, plus four CLIs driven as subprocesses (stream-JSON parsing). An error classifier separates retryable failures from fatal ones, benches a failing provider for a while and hands the question to the next backup. Replies that stall ("could you repeat the question?") count as failures.
- **Memory.** When a call ends, it gets a digest of its people, decisions and dates. A gate decides when a chat question is about past calls and pulls the right one in. A profile keeps lasting facts about the user, each with its source. Everything stays in local files.
- **Rendering.** Answers stream into a custom Markdown renderer with tables, syntax-highlighted code, task lists and LaTeX math, built so half-written Markdown never makes the layout jump.

## Evaluation

Prompt and model changes are measured rather than eyeballed. The harness (cases and format in [`Evals/`](Evals/README.md)) replays realistic call moments through the app's own answer path:

- **Answer quality:** 27 Meeting and Chat cases. Each has rule-based checks: stays silent on small talk, mentions what it must, invents no numbers absent from the call or documents, respects length limits. and a 1–5 score from a second model acting as judge (Claude judges Codex and Codex judges Claude, against a per-case rubric). Each run also records latency: time to first token and time to the first visible words.

  | Model | Meeting: checks · mean score | Chat: checks · mean score | Median wait |
  |---|---|---|---|
  | Codex CLI | 57/59 · 4.23 | 47/47 · 4.18 | ~1 s |
  | Claude Code CLI | 55/59 · 3.85 | 43/47 · 3.64 | ~3 s |

- **Question detection:** 300 labelled spoken lines.

  | Gate | Questions caught | Non-questions answered | Accuracy |
  |---|---|---|---|
  | Rules only | 88% | 15% | 86% |
  | Rules + Core ML model | **93%** | 16% | **88%** |

- **Memory, end to end:** a fixture of sample documents and calls, with checks that digests hold the key facts, the profile keeps only lasting facts, Chat answers from the right call and nothing leaks when memory is off. Both models pass **56/56** checks.

## Engineering

- **The full app is ~23k lines of Swift 6** (strict concurrency) in three modules. `PronoiaCore` holds the pure logic, with no UI, audio or network, so all of it can be unit-tested. `PronoiaAudio` handles capture, and `Pronoia` is the AppKit/SwiftUI app. It has **365 unit tests**.
- **Design previews:** a preview command renders the real UI with made-up content. The screenshots and demo above were made with it.
- **Privacy:** API keys live in the Keychain, and calls, chats and memory are stored only on the Mac. Nothing is sent anywhere except to the model you choose.

## What's in this repository

| Path | What it is |
|---|---|
| [`Sources/PronoiaCore/Brain`](Sources/PronoiaCore/Brain) | Question detection, early-answer rules, answer-stream filters (key points, reasoning tags) |
| [`Sources/PronoiaCore/LLM`](Sources/PronoiaCore/LLM) | Streaming clients for OpenAI-compatible, Anthropic and Gemini APIs; error classification; fallback across models |
| [`Sources/PronoiaCore/References`](Sources/PronoiaCore/References) | BM25 search over reference documents, and packing them into a token budget |
| [`Sources/PronoiaCore/STT`](Sources/PronoiaCore/STT) | Echo gate and echo filtering, reconnect policy |
| [`Sources/PronoiaCore/Eval/EvalChecks.swift`](Sources/PronoiaCore/Eval/EvalChecks.swift) | The rule-based half of answer grading |
| [`Tests/`](Tests/PronoiaCoreTests) | 44 tests for the code above |
| [`Models/`](Models/README.md) | Data prep (Python) and Create ML training for the `NeedsAnswer` classifier, plus the trained model |
| [`Evals/`](Evals/README.md) | 27 Meeting and Chat eval cases and their results |

`Support.swift` holds small stand-ins for types from the full app that this slice doesn't include.

```bash
swift test      # macOS 14.4+, Swift 6
```

## Tech

Swift 6 · SwiftUI · AppKit · AVFoundation · CoreAudio process taps · Speech · Core ML / Create ML · ScreenCaptureKit · Keychain · Python (data prep) · OpenAI, Anthropic, Gemini, Groq, Deepgram APIs
