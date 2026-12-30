Guitar VST3 Plugins

A suite of guitar effect plugins built with MATLAB's audioPlugin framework for VST3 export.
All effects use sample-rate-aware state resets, stereo-safe buffer handling, and dry/wet mixing where applicable.

-------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------

PLUGINS

SoftClipOverdrive: Soft-clipping overdrive with Transparent (90 Hz high-pass, symmetric tanh) and MidBoost (720 Hz pre-clip boost, asymmetric tanh/rational blend) voicings, plus Drive, Tone, Level, and Mix.

HardClipOverdrive: Hard-clipping overdrive switching between OCD style (75 Hz high-pass, higher clamp ceiling) and Klon style (slight 1 kHz mid push, lower ceiling, drive-tapered clean blend), with Drive, Tone, Level, and Mix.

DiscreteTransistorOverdrive: Cascaded JFET/transistor-style overdrive featuring an 85 Hz input high-pass, interstage high-shelf EQ, two nonlinear stages with a DC blocker, and Gain, Tone, Level, and Mix.

Compressor: Piecewise amplitude compressor using dB Threshold, log-mapped Ratio, optional AutoMakeup gain, Gain, and Mix.

Tremolo: Unipolar amplitude modulator with Sine and Square LFOs, Rate, Depth, and Level.

AmpInTheBox: Preamp/EQ/cabinet chain with British and American voicings, 3-band EQ, power-amp sag feel, and master output stage.

Chorus: Stereo circular-buffer chorus with quadrature LFO modulation, fractional delay interpolation, Analog/Bright damping, Rate, Depth, CenterDelay, Mix, and Volume.

Reverb: Algorithmic stereo reverb with pre-delay, Room/Hall comb-tank spacing, internal damping, Schroeder all-pass diffusion, and Decay/Mix controls.

-------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------

Repo Notes

Base MATLAB .m classes and compiled .vst3 binaries are kept organized. Plugins were coded and assembled in MATLAB R2026a.
