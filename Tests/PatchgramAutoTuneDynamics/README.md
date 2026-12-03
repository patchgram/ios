# Moving-voice autotune regressions

Run `python3 Tests/PatchgramAutoTuneDynamics/run.py` from the repository root.
This compiles only the native DSP and host test harness, with AddressSanitizer
and UndefinedBehaviorSanitizer. It does not build or run the application and
uses no recorded voice or other private media.

## Observable contract

At full strength, a voiced fundamental that moves within the attraction region
of one allowed note should remain close to that note in the resulting audio.
The tests catch ineffective correction, audible pitch modulation introduced by
the shifter, late correction of short voiced notes, and callback-size-dependent
stream processing. They exercise the public PCM16 C API at the recorder's real
48 kHz rate and never read the implementation's pitch detector or other state.

Fixtures use continuous phase, a fundamental plus three harmonics, and explicit
musical target frequencies. The vibrato excursions are 10–80 cents sharp of
A3 or C3. In C major, both stay closer to their selected target than adjacent
allowed notes for the entire fixture; a changing target cannot explain output
pitch movement. Other fixtures cover a slow within-note glide, 180-ms vowels
with 8-ms attack/release and 100-ms silent gaps, and a B3-to-D4 note transition.
The moving fixture is processed using both 960-frame and 137-frame callbacks;
those PCM outputs must be identical.

## Independent measurement and tolerances

A Hann-window spectral scan estimates the strongest fundamental in a band
extending three semitones above/below the target, followed by parabolic peak
interpolation. The search is wide enough to find mistuned input or output and
does not read a bin fixed at the target. Four-harmonic reference signals at five
known musical frequencies independently calibrate the estimator to within two
cents. The fixture frequencies and harmonics are below the 8 kHz Nyquist limit
of the analysis decimation.

Vibrato uses 80-ms windows at 25-ms intervals after 350 ms of startup
(100-ms windows for low C3). At least 90% of the estimated output pitches must
be within 20 cents of the intended note: one fifth of a chromatic semitone,
well above the estimator's stationary calibration error. This permits isolated
crossfade artifacts but rejects persistent musical detuning. The slow glide
uses the same window and tolerance, starting after 250 ms. It is an explicit
full-strength pitch-lock acceptance criterion, not a claim about human listening
thresholds or a requirement that every transient sample be pitch-perfect.

Short vowels are measured over 90–150 ms after each onset, with a 25-cent limit.
The transition fixture gives 100 ms before the measurement window begins after
the note change and uses the same 20-cent criterion. These checks permit startup
and retuning; they are not zero-latency assertions. The synthetic fixtures do
not establish intelligibility, formant preservation, actual device capture
formats, or the behavior of noisy real speech.

## Observed baseline

Against commit `3a41e1a0ad`, the suite passes 9 of 11 checks:

| Output fixture | Median absolute error | 90th percentile | Maximum | Result |
| --- | ---: | ---: | ---: | --- |
| A3, 5 Hz vibrato | 23.08 cents | 92.56 cents | 149.99 cents | fails |
| C3, 4 Hz vibrato | 26.00 cents | 36.23 cents | 37.06 cents | fails |
| A3, slow glide | 1.94 cents | 2.08 cents | 54.94 cents | passes |
| Five short B3 vowels | — | 6.36 cents | 6.36 cents | passes |
| B3-to-D4 transition | 0.07 cents | 0.11 cents | 0.11 cents | passes |

A temporary diagnostic that only stopped the shifter window from changing
reduced A3 vibrato's 90th-percentile error to 39.15 cents. Slowing only window
updates to 300 ms reduced it to 38.91 cents. These isolate window retiming as a
contributor to pitch modulation; neither diagnostic fully satisfies pitch lock,
and neither was applied to production code.

A3's input repeatedly crosses 225 Hz, where rounding the raw input frequency
changes the number of shifter periods from four to five. A diagnostic that
instead derives this integer count from the selected target note (undoing manual
transposition for the input reference) avoids that discontinuity. Combined with
a 16-ms detector comparison, 5-ms analysis hop, 2-ms correction smoothing, and
200-ms window smoothing, this passed all 11 dynamic checks and all 33 existing
steady/integration checks. Initializing the window while the wet level is below
0.01 gave A3/C3 vibrato 90th-percentile errors of 10.05/5.41 cents, slow glide
1.42 cents, short vowels at most 0.40 cents, and note transition 0.71 cents.
These are measurements of a temporary diagnostic, not assertions about a device
recording or application build.

## Current fix verification

The production fix uses the selected musical note to choose an integer grain
count, so vibrato within one note cannot jump between grain sizes. Pitch
correction at full strength responds in 2 ms, independently of the slower
200-ms grain-window adaptation; lower strengths retain softer partial
correction. The detector compares 16 ms at 5-ms hops and starts once its
actual comparison/lag history is available.

Additional checks now include a 100-ms first vowel, changing the key, changing
major to minor, and exact bypass of moving input when disabled. At the final
production revision, all 15 dynamic checks and 33 steady/integration checks
pass under AddressSanitizer and UndefinedBehaviorSanitizer. A3/C3 vibrato
90th-percentile errors are 10.26/5.22 cents, key/scale-shifted A-sharp 5.39 cents,
100-ms vowel attack 0.48 cents, and the note-transition fixture 0.74 cents.

The steady suite also extracts the actual capture and processing rates from
ManagedAudioRecorder. A 150-Hz voice captured at 48 kHz must reach D3
(146.83 Hz), preventing regression to the previous 16-kHz DSP argument.
The encoder's 960-sample, 1920-byte PCM packet remains unchanged.

These measurements establish the requested pitch-lock behavior on voiced
fixtures. Device recordings still need a separately authorized app build and
listening check; they do not establish commercial-plugin parity or formant
preservation on arbitrary speech.
