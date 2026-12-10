# Evals

Pronoia measures prompt and model changes instead of judging them by eye. Each case is a realistic moment from a call, replayed through the app's own answer path. Each answer is then checked by rules and scored by a second model.

## A case

`cases/<mode>/*.json` holds one moment each:

- `conversation`: what was said and by whom (`them` / `me`), with `ago` in seconds before the answer is asked for.
- `trigger`: what starts the answer. `answer` (⌘1), `clarify` (⌘2), `followUp` (⌘3), `recap` (⌘4), `auto` (Pronoia noticed a question on its own) or `typed`.
- `documents`: reference files the answer may use, such as an agenda or notes.
- `checks`: verified without AI by [`EvalChecks.swift`](../Sources/PronoiaCore/Eval/EvalChecks.swift). Examples: stays silent on small talk, words it must or must not use, a word limit, first person or not, and no numbers that don't appear in the call or the documents.
- `rubric`: what a good answer does, for the judge.

## Judging

Each answer gets a score of 1–5 and one line explaining why, from the other model: Claude judges Codex and Codex judges Claude, against the case's rubric. Every run also records time to first token and time to the first words on screen.

## Results (27 Meeting and Chat cases)

| Model | Meeting checks | Meeting score | Chat checks | Chat score | Median wait |
|---|---|---|---|---|---|
| Codex CLI | 57/59 | 4.23 | 47/47 | 4.18 | ~1 s |
| Claude Code CLI | 55/59 | 3.85 | 43/47 | 3.64 | ~3 s |

The runner, the judge prompt and the full reports are part of the private app.
