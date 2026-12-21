#!/bin/bash
# score.sh <manifest tag> <model tag> [model dir]   -> raw, round-4 checks, round-7 checks
A=~/.cache/hearingsense/ami; E=packages/QwenRuntime/.build/release/hs-qwen-eval
[ -n "$3" ] && export HS_QWEN_MODEL_DIR="$3"
C="factscore --manifest $A/manifest_x_$1.json --style quoted --quoted people,gaps --texts --reports --drafts $A/out/drafts_$2_x_$1.json"
$E $C --raw > $A/out/x_$1_$2_raw.txt 2>&1; echo "$1 $2 raw: $(grep '^total' $A/out/x_$1_$2_raw.txt)"
$E $C --no-reply-check > $A/out/x_$1_$2_r4.txt 2>&1; echo "$1 $2 r4:  $(grep '^total' $A/out/x_$1_$2_r4.txt)"
$E $C --reply-judge --reply-rewrite > $A/out/x_$1_$2_r7.txt 2>&1; echo "$1 $2 r7:  $(grep '^total' $A/out/x_$1_$2_r7.txt)"
