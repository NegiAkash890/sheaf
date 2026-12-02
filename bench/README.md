# Evals

Sheaf is checked two ways: unit tests (`swift test`, run in CI) and evals that need real local models, which you run on your own Mac.

## What is measured
| Eval | What it answers | Data | Runner |
|---|---|---|---|
| Golden naming and grouping | Does it group the right files and name them well? Scored as pair precision, recall and F1 | `golden/golden.json` on `Fixtures/golden-folder` (a fictional person's files) | `golden/run.py` |
| Search ranking | Does the right file appear in the top 1, 3, 5? Reports recall@k and MRR | `search-eval.json` on the sample folder | `search-eval.py` |
| Photos, perf, scale | Photo understanding, speed, large folders | `photo-eval.json`, `perf.py`, `scale-*.md` | see each file |

`golden/runs/` holds every recorded run so changes can be compared side by side.

## Run it
1. Install [Ollama](https://ollama.com) and pull the models you want to compare.
2. `swift build`
3. `python3 bench/golden/run.py "my-run" <chat model|keywords> [embed model]`
4. `python3 bench/search-eval.py "label|embed model"`

Results are written next to the scripts. Numbers depend on the model and your Mac, so compare runs on the same machine.

## Rules we hold ourselves to
- The golden file is never shown to Sheaf; it only scores the output.
- A change that lowers a score needs a reason in the PR.
- The fixtures are fictional. Do not add real personal files.
