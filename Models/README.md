# NeedsAnswer.mlmodel

A small text classifier (Create ML, BERT embeddings, about 1.4 MB) that decides whether a spoken line needs an answer (`answer` / `skip`). It backs up the hand-written rules in [`QuestionExtractor`](../Sources/PronoiaCore/Brain/QuestionExtractor.swift). If the rules miss a line but the model scores it 0.8 or higher, Pronoia answers it on its own, unless the line is small talk. Early answers still use the rules alone. The app reaches the model through the hook in [`QuestionModel.swift`](../Sources/PronoiaCore/Brain/QuestionModel.swift).

## Data

The data comes from the SwDA, MRDA and DailyDialog parts of the SILICONE benchmark (Hugging Face `eusip/silicone`), as CSV files named `swda-train.csv`, `mrda-dev.csv`, `dyda-test.csv` and so on. Dialogue acts that are questions or requests are labelled `answer`. Statements, backchannels and answers are labelled `skip`. The label lists are in [`prep.py`](prep.py).

`prep.py` normalises the text the way speech-to-text writes it (lowercase, no punctuation). It keeps every positive line and caps the negatives at 2× the positives for each corpus, so no corpus outweighs the others. Exact duplicates are removed.

## Train

```bash
mkdir -p work/data
python3 Models/prep.py path/to/csv work/data
swift Models/train.swift work            # over an hour on a laptop; writes work/NeedsAnswer.mlmodel
swift Models/train.swift work maxent     # a fast baseline to compare against
```

## Results

- **87%** accuracy on the held-out test split.
- On 50 new meeting questions and 50 remarks, the rules alone answered 45 of the questions and 1 remark. Rules plus the model answered 48 questions and the same 1 remark.
- On the app's set of 300 labelled spoken lines, detection rose from 88% to **93%** of questions caught, and overall accuracy from 86% to **88%**.

DailyDialog is licensed CC BY-NC-SA (non-commercial), and Switchboard comes from the LDC.
