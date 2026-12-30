# Source-backed technical verification — Musical Intelligence Pilots 1–5 corrections

**Review date:** 2026-12-30  
**Corpus revision examined:** `cff0b016acc4bfdc1cab91151c44b030934c67b2`  
**Scope:** Six corrections recorded in the AI-assisted internal review: MUS-007, DSP-006, DSP-009, DSP-029, DSP-030 and DSP-039.

## Purpose and limits

This is a focused source-backed technical check of the six corrected target responses. It is not an independent human specialist review, legal opinion, rights clearance, or approval to train. External references were consulted to verify technical propositions; no substantial source text has been copied into the examples. The corpus examples remain original first-principles authoring.

The work does not use or alter the 33-case benchmark. It does not authorise training, fine-tuning, distillation, model provisioning, inference or Android integration.

## Findings

| Example | Verification result | Evidence and conclusion |
|---|---|---|
| MUS-007 — cadence | **Supported** | Open Music Theory 2e defines an authentic cadence as V–I (or V–i in minor) and a perfect authentic cadence by root-position dominant and tonic chords plus scale degree 1 in the highest voice of the tonic chord. The example correctly separates the general authentic-cadence progression from the additional PAC conditions and qualifies its discussion to common-practice tonal harmony. |
| DSP-006 — anti-alias filter | **Supported; wording tightened** | National Instruments explains that a realizable anti-alias filter has a non-zero transition band: the passband ends below the stopband, with gradual attenuation between them. Analog Devices likewise notes that a practical filter cannot have an ideal brick-wall response. The target response now states the practical design relationship explicitly for 48 kHz / 24 kHz Nyquist without prescribing a universal filter cutoff or slope. |
| DSP-009 — peak, RMS and loudness | **Supported** | AES material distinguishes sample peaks from inter-sample peaks and explains that true-peak estimation uses oversampling. ITU-R BS.1770 is the formal recommendation for programme loudness and true-peak audio-level algorithms. The response appropriately distinguishes maximum signal magnitude, RMS amplitude level and perceptual loudness, and qualifies the RMS/power relationship by fixed impedance. |
| DSP-029 — ADSR envelope | **Supported** | Roland's synthesizer documentation defines attack, decay, sustain and release in the same order: sustain is a level held while the key remains pressed; release begins when the key is released. Native Instruments' ADSR explanation is consistent. The example appropriately distinguishes the envelope stages from a sound's transient onset and avoids implying that every percussive sound has a sustained plateau. |
| DSP-030 — crest factor | **Supported** | The Audio Engineering Society Pro Audio Reference defines crest factor as peak-to-RMS ratio over a stated time interval. Ecma TR/105 gives the ratio of maximum absolute signal value to RMS and its decibel expression. The example correctly expresses crest factor as peak level minus RMS level in dB when consistent measurement conventions and interval are used. |
| DSP-039 — RT60 | **Supported; method clarified** | NTi Audio defines reverberation time as the time for sound-pressure level to decrease by 60 dB. Its XL2 manual describes T20 and T30 measurements and extrapolation to RT60 using the measured decay slope; the manual references ISO 3382 and ASTM E2235 measurement methods. The target response now distinguishes the 60 dB definition from estimating it when the full decay range is unavailable above the noise floor. |

## Source register

1. Open Music Theory 2e, “Authentic Cadences”: https://human.libretexts.org/Bookshelves/Music/Music_Theory/Open_Music_Theory_2e_(Gotham_et_al.)/04%3A_Diatonic_Harmony_Tonicization_and_Modulation/4.01%3A_Introduction_to_Harmony_Cadences_and_Phrase_Endings
2. National Instruments, “Anti-Aliasing Filters and Their Usage Explained” (updated 2026-01-27): https://www.ni.com/en/shop/data-acquisition/measurement-fundamentals/analog-fundamentals/anti-aliasing-filters-and-their-usage-explained..html
3. Analog Devices, “Filter Basics: Anti-Aliasing”: https://www.analog.com/en/resources/technical-articles/guide-to-antialiasing-filter-basics.html
4. International Telecommunication Union, Recommendation ITU-R BS.1770, “Algorithms to measure audio programme loudness and true-peak audio level” (BS.1770-6, 2026-12): https://www.itu.int/rec/R-REC-BS.1770/en
5. Audio Engineering Society, Pro Audio Reference: https://aes.org/resources/par/
6. Audio Engineering Society, Loudness Project — “True peaks”: https://aes.org/resources/audio-topics/loudness-project/learn-more/
7. Roland, S-1 Owner's Manual, “Creating sounds” / ENV section: https://static.roland.com/assets/media/pdf/S-1_eng02_W.pdf
8. National Instruments, “ADSR explained”: https://www.native-instruments.com/blogs/blog/adsr-explained
9. Ecma International, ECMA TR/105, “A Shaped Noise File Representative of Speech,” crest-factor definition: https://dev.ecma-international.org/wp-content/uploads/ECMA_TR-105_1st_edition_december_2012.pdf
10. NTi Audio, “Reverberation Time Measurement (RT60)”: https://www.nti-audio.com/en/applications/room-building-acoustics/reverberation-time
11. NTi Audio, XL2-TA Manual, “Reverberation Time,” including T20/T30 methods: https://www.nti-audio.com/wp-content/uploads/XL2-TA-Manual.pdf

## Changes made

Two target responses were tightened to remove avoidable ambiguity while preserving example IDs, prompts, objectives, splits and duplicate groups:

- **DSP-006:** explicitly states that the passband edge is below Nyquist and sufficient stopband attenuation is reached by the Nyquist boundary.
- **DSP-039:** explicitly describes T20/T30 as shorter measured decay segments extrapolated to RT60 when a full 60 dB range is unavailable above the noise floor.

No other target response was changed in this milestone.

## Status after verification

- Six corrected examples checked against external technical references.
- Two wording refinements applied (DSP-006 and DSP-039).
- Pilot counts, IDs, prompts, objectives, splits and duplicate groups preserved.
- All 167 examples in Pilots 1–5 remain `review_status=draft`.
- All 167 examples in Pilots 1–5 remain `licence_review=pending`.
- The 50 Pilot 6 product-knowledge examples remain source-reviewed with licence review pending.
- No dataset is approved for training.
- The independent specialist-review gate remains unmet; this report does not waive or replace it.
