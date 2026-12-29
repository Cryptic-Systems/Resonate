# Preliminary compact candidate register

Research snapshot: 29 December 2026. **Decision update:** SmolLM2-360M-Instruct Q4_K_M is approved as the primary experimental foundation (research only, not production). SmolLM2-135M-Instruct Q4_K_M is the first baseline comparator. The remaining entries are research candidates, not approved dependencies. All file sizes below are publisher/quantizer-reported reference sizes; the complete package must be measured locally with the lab audit tool.

| Candidate | Variant | Reported weight file | Licence | Initial assessment |
|---|---|---:|---|---|
| LiquidAI LFM2.5-350M | Q4_K_M GGUF | 229 MB | LFM Open License v1.0 | Strong edge-oriented, text-only candidate; licence requires legal review because commercial use by an entity at or above USD 10M annual revenue is not granted by this licence. |
| LiquidAI LFM2.5-350M | Q5_K_M GGUF | 260 MB | LFM Open License v1.0 | Higher-precision alternative; same licence gate. |
| LiquidAI LFM2.5-350M | Q6_K GGUF | 293 MB | LFM Open License v1.0 | Technically close to the 300 MB decimal cap; insufficient packaging headroom until complete package is measured. |
| SmolLM2-360M-Instruct | Q4_K_M GGUF | 271 MB | Apache 2.0 | **Approved primary experimental foundation**; complete package and target-device performance still need measurement. |
| SmolLM2-360M-Instruct | Q3_K_L GGUF | 246 MB | Apache 2.0 | Smaller alternative; quantify quality loss against Q4_K_M. |
| SmolLM2-135M-Instruct | Q4_K_M GGUF | 105 MB | Apache 2.0 | **Approved lightweight comparison baseline**; exact artifact revision and hashes pinned in the candidate lock. Reference upstream weight revision and SHA-256 are pinned; whether the third-party converter consumed that exact blob remains unverified. Exact byte/package size also remains to be verified. |
| Qwen2.5-0.5B-Instruct | common Q4_K_M GGUF | about 491 MB | Apache 2.0 | Exceeds the package ceiling; retain only as a non-deployable reference if resources allow. |
| Qwen3-0.6B | quantised variants | verify exact artefact | Apache 2.0 | Reference comparator; do not assume it can meet the package cap. |

## Candidate-specific findings

### LFM2.5-350M

The official model card describes a 350M-parameter, text-only model with a hybrid architecture (10 gated convolution blocks and 6 grouped-query-attention blocks), 32K context, 65,536-token vocabulary and support for 9 languages. The GGUF repository reports Q4_0 at 219 MB, Q4_K_M at 229 MB, Q5_K_M at 260 MB, Q6_K at 293 MB and Q8_0 at 379 MB. These figures make it an attractive size/performance experiment, but the Q6 file leaves little room under the 300 MB complete-package ceiling.

**Licence gate:** LFM Open License v1.0 allows commercial use only while the legal entity remains below the stated USD 10M annual-revenue threshold; commercial use at or above that threshold is not licensed under the published terms. This is not Apache/MIT. Obtain legal review and confirm applicability to Resonate's distribution model before any product adoption or redistribution. A licence gate is a hard selection constraint, not a footnote.

### SmolLM2-360M-Instruct

The upstream SmolLM2 family is Apache 2.0 and intended for lightweight on-device language-model use. A published GGUF quantisation repository reports 271 MB for Q4_K_M and 246 MB for Q3_K_L. This is a promising primary path because it is within the cap at the file level and has a permissive upstream licence. The quantised derivative's provenance and attribution should still be recorded. The 360M parameter count does not guarantee adequate musical knowledge; evaluate against the music-specific suite.

### SmolLM2-135M-Instruct

A third-party GGUF listing reports a Q4_K_M file around 105 MB. Use it as the approved low-footprint comparison baseline, not as the assumed winner. Its published 105 MB artifact is about 61.3% smaller than the 360M candidate's reported 271 MB file. This does not prove an equivalent reduction in installed APK size or complete package size. The smaller capacity may produce shallow explanations, poor multi-turn consistency or unreliable boundary handling. The exact GGUF revision and hashes are pinned in `approved_candidate_lock.json`; the pinned upstream reference weight is `6b3d851cd28e23bd801765dc95ba124bdbc19d52` (SHA-256 `5af571cbf074e6d21a03528d2330792e532ca608f24ac70a143f6b369968ab8c`), but the public conversion record does not attest that this exact blob was consumed.

### Qwen

The Qwen2.5-0.5B-Instruct GGUF listing reports Q4_K_M around 491 MB, above the 300 MB cap. Qwen remains useful as a quality reference only unless a complete deployable variant can be measured below the ceiling without unacceptable degradation. Do not use aggressive quantisation merely to force a model under the limit.

## Sources

- LFM2.5-350M model card: https://huggingface.co/LiquidAI/LFM2.5-350M
- LFM2.5-350M GGUF quantisation files and sizes: https://huggingface.co/LiquidAI/LFM2.5-350M-GGUF
- LFM Open License v1.0: https://huggingface.co/LiquidAI/LFM2.5-350M-GGUF/blob/main/LICENSE
- SmolLM2-360M-Instruct upstream model: https://huggingface.co/HuggingFaceTB/SmolLM2-360M-Instruct
- SmolLM2-360M-Instruct GGUF quantisation files and sizes: https://huggingface.co/lmstudio-community/SmolLM2-360M-Instruct-GGUF
- SmolLM2-135M-Instruct GGUF quantisation files and sizes: https://huggingface.co/bartowski/SmolLM2-135M-Instruct-GGUF
- Qwen2.5-0.5B-Instruct GGUF quantisation files and sizes: https://huggingface.co/Qwen/Qwen2.5-0.5B-Instruct-GGUF

## Selection status

No production model is selected. The product owner approved SmolLM2-360M Q4_K_M as the primary experimental foundation and SmolLM2-135M Q4_K_M as the lightweight comparison baseline. Compare these two first under the same offline musical benchmark. Keep LFM2.5 behind its legal gate. Test Q3/Q5/Q6 only as controlled compression variants. A model must pass the 300,000,000-byte complete-package gate, the music and Resonate rubric, all critical exclusion/privacy checks, and Android device measurements before production selection.


## Product-owner decision — primary experimental candidate (29 December 2026)

**SmolLM2-360M-Instruct is approved as the primary experimental foundation**, with Q4_K_M as the first quantisation to evaluate. This approval does not make it the production model and does not authorise automatic weight downloads, Android runtime integration or release packaging.

The reported 271 MB figure is for the quantised weight artefact, not the complete model package. The exact revision, tokenizer, quantiser provenance, licence notices and SHA-256 hashes must be pinned. The complete package must pass the exact 300,000,000-byte audit.

The first experiment compares SmolLM2-360M Q4_K_M with the SmolLM2-135M baseline. LFM2.5 remains a gated comparator pending legal review. The 360M candidate must pass the music/Resonate held-out rubric, zero-critical-violation requirement and Android device measurements before any production decision.

**Ownership remains hybrid:** Resonate owns its original music specialisation assets, evaluation, adaptation work and product implementation; upstream pretrained weights remain under their upstream licence. No claim of wholly Resonate-owned base weights is permitted.
