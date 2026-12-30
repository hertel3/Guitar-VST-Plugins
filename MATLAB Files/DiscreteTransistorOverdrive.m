classdef DiscreteTransistorOverdrive < audioPlugin
    % DiscreteTransistorOverdrive Cascaded discrete transistor/JFET overdrive (Blues Driver style).
    % Simulates multi-stage JFET/BJT saturation, asymmetric bias shift, and interstage EQ
    % without an op-amp feedback clipping loop in a single standard voicing.

    properties
        Gain = 0.50
        Tone = 3400
        Level = 0.70
        Mix = 1.00
    end

    properties (Constant)
        PluginInterface = audioPluginInterface( ...
            audioPluginParameter('Gain', ...
                'DisplayName', 'Gain', ...
                'Mapping', {'lin', 0, 1}, ...
                'Style', 'rotaryknob', ...
                'Layout', [1, 1], ...
                'DisplayNameLocation', 'below'), ...
            audioPluginParameter('Tone', ...
                'DisplayName', 'Tone', ...
                'Label', 'Hz', ...
                'Mapping', {'log', 800, 7000}, ...
                'Style', 'rotaryknob', ...
                'Layout', [1, 2], ...
                'DisplayNameLocation', 'below'), ...
            audioPluginParameter('Level', ...
                'DisplayName', 'Level', ...
                'Mapping', {'lin', 0, 1.5}, ...
                'Style', 'rotaryknob', ...
                'Layout', [1, 3], ...
                'DisplayNameLocation', 'below'), ...
            audioPluginParameter('Mix', ...
                'DisplayName', 'Dry/Wet Mix', ...
                'Mapping', {'lin', 0, 1}, ...
                'Style', 'rotaryknob', ...
                'Layout', [1, 4], ...
                'DisplayNameLocation', 'below'), ...
            audioPluginGridLayout( ...
                'RowHeight', [115, 24], ...
                'ColumnWidth', [135, 135, 135, 135], ...
                'RowSpacing', 8, ...
                'ColumnSpacing', 12, ...
                'Padding', [14, 14, 14, 14]), ...
            'PluginName', 'DiscreteTransistorOverdrive', ...
            'VendorName', 'CustomDSP', ...
            'VendorVersion', '1.0.0', ...
            'UniqueId', 'DTOD')
    end

    properties (Access = private)
        % Biquad filter coefficients [b0 b1 b2] and [1 a1 a2]
        InputB = [1 0 0]
        InputA = [1 0 0]
        InterB = [1 0 0]
        InterA = [1 0 0]
        PostB = [1 0 0]
        PostA = [1 0 0]

        % Filter states (2 states x 2 stereo channels)
        InputZ = zeros(2, 2)
        InterZ = zeros(2, 2)
        PostZ = zeros(2, 2)

        % DC blocking state after asymmetric transistor saturation (1 x 2 channels)
        DcPrevX = zeros(1, 2)
        DcPrevY = zeros(1, 2)
        DcAlpha = 0.996

        % Cached sample rate
        SampleRate = 48000
    end

    methods
        function plugin = DiscreteTransistorOverdrive()
            updateFilters(plugin);
        end

        function out = process(plugin, in)
            dry = in;

            % 1. Input coupling & low-end voicing (85 Hz high-pass)
            [stage1In, plugin.InputZ] = filter(plugin.InputB, plugin.InputA, in, plugin.InputZ);

            % 2. First discrete JFET gain stage (warm, asymmetric rail saturation)
            g1 = 1.4 + 9.5 * (plugin.Gain ^ 1.3);
            v1 = stage1In * g1;
            % Asymmetric JFET transfer curve (softer positive pinch-off, firmer negative rail)
            stage1Out = tanh(v1 + 0.14 * (v1 .^ 2)) - tanh(0.14 * (v1 .^ 2));

            % 3. Interstage treble-emphasis / bass-tightening network
            [stage2In, plugin.InterZ] = filter(plugin.InterB, plugin.InterA, stage1Out, plugin.InterZ);

            % 4. Second cascaded discrete transistor stage (amp-like breakup & compression)
            g2 = 1.1 + 7.5 * (plugin.Gain ^ 1.5);
            v2 = stage2In * g2;
            pos2 = tanh(v2);
            neg2 = v2 ./ sqrt(1 + 1.35 * (v2 .^ 2));
            stage2Out = 0.52 * pos2 + 0.48 * neg2;

            % 5. Interstage DC-blocking capacitor simulation (removes bias shift from asymmetry)
            numSamples = size(stage2Out, 1);
            numChans = size(stage2Out, 2);
            dcBlocked = zeros(numSamples, numChans);
            alpha = plugin.DcAlpha;
            prevX = plugin.DcPrevX;
            prevY = plugin.DcPrevY;

            for ch = 1:numChans
                px = prevX(ch);
                py = prevY(ch);
                for n = 1:numSamples
                    x = stage2Out(n, ch);
                    y = x - px + alpha * py;
                    dcBlocked(n, ch) = y;
                    px = x;
                    py = y;
                end
                prevX(ch) = px;
                prevY(ch) = py;
            end
            plugin.DcPrevX = prevX;
            plugin.DcPrevY = prevY;

            % 6. Post-clipping passive tone control
            [wet, plugin.PostZ] = filter(plugin.PostB, plugin.PostA, dcBlocked, plugin.PostZ);

            % 7. Output level and parallel dry/wet blend
            wet = wet * plugin.Level;
            out = (1 - plugin.Mix) * dry + plugin.Mix * wet;
        end

        function reset(plugin)
            plugin.SampleRate = getSampleRate(plugin);
            plugin.InputZ = zeros(2, 2);
            plugin.InterZ = zeros(2, 2);
            plugin.PostZ = zeros(2, 2);
            plugin.DcPrevX = zeros(1, 2);
            plugin.DcPrevY = zeros(1, 2);

            % ~10 Hz DC blocker coefficient scaled to sample rate
            plugin.DcAlpha = exp(-2 * pi * 10 / plugin.SampleRate);
            updateFilters(plugin);
        end

        function set.Tone(plugin, val)
            plugin.Tone = val;
            updateFilters(plugin);
        end
    end

    methods (Access = private)
        function updateFilters(plugin)
            fs = plugin.SampleRate;

            % Standard input coupling: 85 Hz high-pass
            [plugin.InputB, plugin.InputA] = designHighPass(85, 0.707, fs);

            % Interstage EQ between Stage 1 and Stage 2:
            % Gentle upper-mid/presence shelf (+3.5 dB at 1.4 kHz)
            [plugin.InterB, plugin.InterA] = designHighShelf(1400, 0.707, 3.5, fs);

            % Post-clipping low-pass tone control
            [plugin.PostB, plugin.PostA] = designLowPass(plugin.Tone, 0.707, fs);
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