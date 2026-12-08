---
description: Parse a transcript, meeting minutes or correspondence into quoted facts, hypotheses, gaps, customer questions and risks.
argumentHint: "<path to a file or raw/case folder> [case-id]"
---

# /interview

Load skill `1c-analyst-interview` and analyze the given meeting material. Write the document and the reply in Russian.

## Steps

1. Determine the input files: the path from the command arguments; if none is given, ask the user to name a file in `raw/` or paste the meeting minutes.
2. Work on ready text (`.txt`, `.md`, `.docx`) immediately, without `GEMINI_API_KEY`. If an audio or video file is passed, check that `transcribe` and the key are available; if not, suggest a text transcript instead.
3. If the input contains the customer's real personal data, warn the user: in DSH (preset «1С Аналитик»), suggest enabling `/pii`; in other tools, suggest anonymizing the file first.
4. Create `elicitation.md` with the four mandatory tables («Факты с цитатой», «Гипотезы», «Пробелы и вопросы заказчику», «Риски и ограничения») and the customer glossary.
5. In the reply, give a short summary: the number of extracted facts, hypotheses, blocking questions and risks, the path to the saved file and a ready list of questions to send to the customer.
