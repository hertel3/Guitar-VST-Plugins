classdef AmpInTheBox < audioPlugin
    % AmpInTheBox Guitar amp-in-the-box VST3 model with 3-band EQ, power saturation, and always-on cab sim.
    % British (false): punchier upper-mid bark and tighter low-end power compression.
    % American (true): cleaner low-end headroom, scooped-to-balanced mids, and bright chime.

    properties
        Voicing = false
        Gain = 0.55
        Bass = 0.50
        Mid = 0.55
        Treble = 0.60
        Master = 0.80
    end

    properties (Constant)
        PluginInterface = audioPluginInterface( ...
            audioPluginParameter('Voicing', ...
                'DisplayName', 'Voicing', ...
                'Mapping', {'enum', 'British', 'American'}, ...
                'Style', 'dropdown', ...
                'Layout', [2, 1], ...
                'DisplayNameLocation', 'above'), ...
            audioPluginParameter('Gain', ...
                'DisplayName', 'Gain', ...
                'Mapping', {'lin', 0, 1}, ...
                'Style', 'rotaryknob', ...
                'Layout', [4, 1], ...
                'DisplayNameLocation', 'below'), ...
            audioPluginParameter('Bass', ...
                'DisplayName', 'Bass', ...
                'Mapping', {'lin', 0, 1}, ...
                'Style', 'rotaryknob', ...
                'Layout', [4, 2], ...
                'DisplayNameLocation', 'below'), ...
            audioPluginParameter('Mid', ...
                'DisplayName', 'Mid', ...
                'Mapping', {'lin', 0, 1}, ...
                'Style', 'rotaryknob', ...
                'Layout', [4, 3], ...
                'DisplayNameLocation', 'below'), ...
            audioPluginParameter('Treble', ...
                'DisplayName', 'Treble', ...
                'Mapping', {'lin', 0, 1}, ...
                'Style', 'rotaryknob', ...
                'Layout', [4, 4], ...
                'DisplayNameLocation', 'below'), ...
            audioPluginParameter('Master', ...
                'DisplayName', 'Master', ...
                'Mapping', {'lin', 0, 1.5}, ...
                'Style', 'rotaryknob', ...
                'Layout', [4, 5], ...
                'DisplayNameLocation', 'below'), ...
            audioPluginGridLayout( ...
                'RowHeight', [24, 32, 16, 110, 24], ...
                'ColumnWidth', [140, 140, 140, 140, 140], ...
                'RowSpacing', 8, ...
                'ColumnSpacing', 12, ...
                'Padding', [14, 14, 14, 14]), ...
            'PluginName', 'AmpInTheBox', ...
            'VendorName', 'CustomDSP', ...
            'VendorVersion', '1.0.0', ...
            'UniqueId', 'AITB')
    end

    properties (Access = private)
        % Preamp high-pass & voicing filter
        PreB = [1 0 0]
        PreA = [1 0 0]
        PreZ = zeros(2, 2)

        % 3-band tone stack biquads: Bass (low shelf), Mid (peaking), Treble (high shelf)
        BassB = [1 0 0]
        BassA = [1 0 0]
        BassZ = zeros(2, 2)

        MidB = [1 0 0]
        MidA = [1 0 0]
        MidZ = zeros(2, 2)

        TrebleB = [1 0 0]
        TrebleA = [1 0 0]
        TrebleZ = zeros(2, 2)

        % Cabinet simulation biquad (always-on speaker roll-off)
        CabB = [1 0 0]
        CabA = [1 0 0]
        CabZ = zeros(2, 2)

        % Simple envelope follower state per channel for power-stage sag/compression
        EnvState = zeros(1, 2)

        % Cached sample rate
        SampleRate = 48000
    end

    methods
        function plugin = AmpInTheBox()
            updateEQ(plugin);
            updateCab(plugin);
        end

        function out = process(plugin, in)
            numSamples = size(in, 1);
            numChans = size(in, 2);
            fs = plugin.SampleRate;

            % 1. Input high-pass / voicing filter
            [preOut, plugin.PreZ] = filter(plugin.PreB, plugin.PreA, in, plugin.PreZ);

            % 2. Preamp gain + smooth tube-like saturation
            if plugin.Voicing
                preDrive = 1.5 + 16.0 * (plugin.Gain ^ 1.45);
                preSat = tanh(preDrive * preOut) / tanh(max(preDrive * 0.4, 1.0));
            else
                preDrive = 2.0 + 24.0 * (plugin.Gain ^ 1.35);
                % Slight asymmetry for rich odd/even harmonic texture
                xDrive = preDrive * preOut;
                preSat = 0.55 * tanh(xDrive + 0.12 * (xDrive .^ 2)) + 0.45 * tanh(xDrive);
            end

            % 3. 3-Band EQ (Bass, Mid, Treble)
            [eqOut, plugin.BassZ] = filter(plugin.BassB, plugin.BassA, preSat, plugin.BassZ);
            [eqOut, plugin.MidZ] = filter(plugin.MidB, plugin.MidA, eqOut, plugin.MidZ);
            [eqOut, plugin.TrebleZ] = filter(plugin.TrebleB, plugin.TrebleA, eqOut, plugin.TrebleZ);

            % 4. Power-amp sag & output stage saturation
            sagAmt = 0.25 * plugin.Gain;
            attackCoeff = 1 - exp(-1 / (0.005 * fs));
            releaseCoeff = 1 - exp(-1 / (0.080 * fs));
            env = plugin.EnvState;
            pwrOut = zeros(numSamples, numChans);

            for n = 1:numSamples
                for ch = 1:numChans
                    s = eqOut(n, ch);
                    rect = abs(s);
                    if rect > env(ch)
                        env(ch) = env(ch) + attackCoeff * (rect - env(ch));
                    else
                        env(ch) = env(ch) + releaseCoeff * (rect - env(ch));
                    end

                    % Dynamic sag reduces available rail headroom on hard transients
                    rail = max(0.35, 1.0 - sagAmt * min(env(ch), 1.5));
                    pwrOut(n, ch) = rail * tanh(s / rail);
                end
            end
            plugin.EnvState = env;

            % 5. Always-on guitar speaker cabinet low-pass filter
            [finalSig, plugin.CabZ] = filter(plugin.CabB, plugin.CabA, pwrOut, plugin.CabZ);

            out = finalSig * plugin.Master;
        end

        function reset(plugin)
            plugin.SampleRate = getSampleRate(plugin);
            plugin.PreZ = zeros(2, 2);
            plugin.BassZ = zeros(2, 2);
            plugin.MidZ = zeros(2, 2);
            plugin.TrebleZ = zeros(2, 2);
            plugin.CabZ = zeros(2, 2);
            plugin.EnvState = zeros(1, 2);
            updateEQ(plugin);
            updateCab(plugin);
        end

        function set.Voicing(plugin, val)
            plugin.Voicing = logical(val);
            updateEQ(plugin);
            updateCab(plugin);
        end

        function set.Bass(plugin, val)
            plugin.Bass = val;
            updateEQ(plugin);
        end

        function set.Mid(plugin, val)
            plugin.Mid = val;
            updateEQ(plugin);
        end

        function set.Treble(plugin, val)
            plugin.Treble = val;
            updateEQ(plugin);
        end
    end

    methods (Access = private)
        function updateEQ(plugin)
            fs = plugin.SampleRate;

            % Map 0..1 controls to dB boosts/cuts (-12 dB to +12 dB)
            bassDB = 24 * (plugin.Bass - 0.5);
            midDB = 24 * (plugin.Mid - 0.5);
            trebleDB = 24 * (plugin.Treble - 0.5);

            if plugin.Voicing
                % American voicing: lower input HPF, ~550 Hz mid center, ~3.2 kHz treble shelf
                [plugin.PreB, plugin.PreA] = designHighPass(65, 0.707, fs);
                [plugin.BassB, plugin.BassA] = designLowShelf(110, 0.707, bassDB, fs);
                [plugin.MidB, plugin.MidA] = designPeakingEQ(550, 0.9, midDB, fs);
                [plugin.TrebleB, plugin.TrebleA] = designHighShelf(3200, 0.707, trebleDB, fs);
            else
                % British voicing: tighter ~95 Hz input HPF, ~850 Hz mid bark, ~2.4 kHz treble shelf
                [plugin.PreB, plugin.PreA] = designHighPass(95, 0.707, fs);
                [plugin.BassB, plugin.BassA] = designLowShelf(120, 0.707, bassDB, fs);
                [plugin.MidB, plugin.MidA] = designPeakingEQ(850, 1.1, midDB, fs);
                [plugin.TrebleB, plugin.TrebleA] = designHighShelf(2400, 0.707, trebleDB, fs);
            end
        end

        function updateCab(plugin)
            fs = plugin.SampleRate;
            if plugin.Voicing
                % American-style speaker roll-off (~4.8 kHz)
                [plugin.CabB, plugin.CabA] = designLowPass(4800, 0.80, fs);
            else
                % British-style speaker roll-off (~4.2 kHz)
                [plugin.CabB, plugin.CabA] = designLowPass(4200, 0.85, fs);
            end
        end
    end
end

function [b, a] = designHighPass(fc, Q, fs)
    w0 = 2 * pi * min(fc, 0.45 * fs) / fs;
    alpha = sin(w0) / (2 * Q);
    cosw = cos(w0);

    b0 = (1 + cosw) / 2;
    b1 = -(1 + cosw);
    b2 = (1 + cosw) / 2;
    a0 = 1 + alpha;
    a1 = -2 * cosw;
    a2 = 1 - alpha;

    b = [b0, b1, b2] / a0;
    a = [1, a1 / a0, a2 / a0];
end

function [b, a] = designLowPass(fc, Q, fs)
    w0 = 2 * pi * min(fc, 0.45 * fs) / fs;
    alpha = sin(w0) / (2 * Q);
    cosw = cos(w0);

    b0 = (1 - cosw) / 2;
    b1 = 1 - cosw;
    b2 = (1 - cosw) / 2;
    a0 = 1 + alpha;
    a1 = -2 * cosw;
    a2 = 1 - alpha;

    b = [b0, b1, b2] / a0;
    a = [1, a1 / a0, a2 / a0];
end

function [b, a] = designLowShelf(fc, Q, gainDB, fs)
    A = 10 ^ (gainDB / 40);
    w0 = 2 * pi * min(fc, 0.45 * fs) / fs;
    sinw = sin(w0);
    cosw = cos(w0);
    alpha = sinw / (2 * Q);
    beta = 2 * sqrt(A) * alpha;

    b0 = A * ((A + 1) - (A - 1) * cosw + beta);
    b1 = 2 * A * ((A - 1) - (A + 1) * cosw);
    b2 = A * ((A + 1) - (A - 1) * cosw - beta);
    a0 = (A + 1) + (A - 1) * cosw + beta;
    a1 = -2 * ((A - 1) + (A + 1) * cosw);
    a2 = (A + 1) + (A - 1) * cosw - beta;

    b = [b0, b1, b2] / a0;
    a = [1, a1 / a0, a2 / a0];
end

function [b, a] = designHighShelf(fc, Q, gainDB, fs)
    A = 10 ^ (gainDB / 40);
    w0 = 2 * pi * min(fc, 0.45 * fs) / fs;
    sinw = sin(w0);
    cosw = cos(w0);
    alpha = sinw / (2 * Q);
    beta = 2 * sqrt(A) * alpha;

    b0 = A * ((A + 1) + (A - 1) * cosw + beta);
    b1 = -2 * A * ((A - 1) + (A + 1) * cosw);
    b2 = A * ((A + 1) + (A - 1) * cosw - beta);
    a0 = (A + 1) - (A - 1) * cosw + beta;
    a1 = 2 * ((A - 1) - (A + 1) * cosw);
    a2 = (A + 1) - (A - 1) * cosw - beta;

    b = [b0, b1, b2] / a0;
    a = [1, a1 / a0, a2 / a0];
end

function [b, a] = designPeakingEQ(fc, Q, gainDB, fs)
    A = 10 ^ (gainDB / 40);
    w0 = 2 * pi * min(fc, 0.45 * fs) / fs;
    alpha = sin(w0) / (2 * Q);
    cosw = cos(w0);

    b0 = 1 + alpha * A;
    b1 = -2 * cosw;
    b2 = 1 - alpha * A;
    a0 = 1 + alpha / A;
    a1 = -2 * cosw;
    a2 = 1 - alpha / A;

    b = [b0, b1, b2] / a0;
    a = [1, a1 / a0, a2 / a0];
end