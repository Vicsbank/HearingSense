# Recap prompt line: measured and not removed (2026-12-15)

Evidence: Mac (M1 Max), Apple Foundation Models through `swift run hs-semantic-eval recap --split dev|heldout --texts`.
Synthetic scenes only (`Sources/SemanticEvaluation/Resources/conversations.txt`). Forward-only inference. Not run on the
Simulator or on the iPhone. Qwen was not run: the Apple result already decided the question.

Question: `OpenModelRecapProtocol.recapInstructions` contains the line "If the transcript says speech could not be
transcribed, say that part is missing." The postprocessor now leaves such remarks out, so the line asks for text that is
dropped. Does deleting the line cost anything?

| Run | dev: summaries, facts | held-out: summaries, facts | Files |
| --- | --- | --- | --- |
| Commit 16c0879 (before the remark rule) | 2/3, 8/13 | 2/5, 10/26 | `before_session_16c0879_*.txt` |
| Working tree, line present | 2/3, 8/13 | 2/5, 10/26 | `with_line_*.txt` |
| Working tree, line deleted | 1/3, 0/13 | 2/5, 6/26 | `without_line_*.txt` |

The run without the line was repeated once; the dev totals and the per-scene outcomes were the same.

Result: deleting the line lost facts on both splits (dev scene c02 no longer produced a summary; c03 kept one sentence
and no key points). The line stays. The held-out split was only read, not tuned on.

Also seen, and not caused by this work: the Apple-engine numbers are far below the Window 7b record
(`results/conversation_eval_window7b`: dev 3/3 and 13/13, held-out 5/5 and 26/26) already at commit 16c0879. Most
rejections carry `unverifiable_speaker` or `copied_from_transcript`. That needs its own investigation.

One regression of the remark rule was found by this run and fixed before it: in scene c03 the summary's other sentences
were removed and only the remark was left; with the remark dropped the recap was rejected and its key points lost. The
engine now lets the first kept key point stand as the summary in that case (`key_point_promoted`).
