classdef SoftClipOverdrive < audioPlugin
    % SoftClipOverdrive Soft-clipping guitar overdrive with rotary dials and voicing dropdown.
    % Transparent (false): flatter pre-clip EQ, lower gain floor, and gentle symmetric soft clipping.
    % MidBoost (true): 720 Hz pre-clip mid-hump emphasis, asymmetric soft clipping,
    % and clean-signal feed-forward blend.

    properties
        Voicing = false
        Drive = 0.45
        Tone = 2800
        Level = 0.70
        Mix = 1.00
    end

    properties (Constant)
        PluginInterface = audioPluginInterface( ...
            audioPluginParameter('Voicing', ...
                'DisplayName', 'Voicing', ...
                'Mapping', {'enum', 'Transparent', 'MidBoost'}, ...
                'Style', 'dropdown', ...
                'Layout', [2, 1], ...
                'DisplayNameLocation', 'above'), ...
            audioPluginParameter('Drive', ...
                'DisplayName', 'Drive', ...
                'Mapping', {'lin', 0, 1}, ...
                'Style', 'rotaryknob', ...
                'Layout', [4, 1], ...
                'DisplayNameLocation', 'below'), ...
            audioPluginParameter('Tone', ...
                'DisplayName', 'Tone', ...
                'Label', 'Hz', ...
                'Mapping', {'log', 800, 6500}, ...
                'Style', 'rotaryknob', ...
                'Layout', [4, 2], ...
                'DisplayNameLocation', 'below'), ...
            audioPluginParameter('Level', ...
                'DisplayName', 'Level', ...
                'Mapping', {'lin', 0, 1.5}, ...
                'Style', 'rotaryknob', ...
                'Layout', [4, 3], ...
                'DisplayNameLocation', 'below'), ...
            audioPluginParameter('Mix', ...
                'DisplayName', 'Dry/Wet Mix', ...
                'Mapping', {'lin', 0, 1}, ...
                'Style', 'rotaryknob', ...
                'Layout', [4, 4], ...
                'DisplayNameLocation', 'below'), ...
            audioPluginGridLayout( ...
                'RowHeight', [24, 32, 16, 110, 24], ...
                'ColumnWidth', [140, 140, 140, 140], ...
                'RowSpacing', 8, ...
                'ColumnSpacing', 12, ...
                'Padding', [14, 14, 14, 14]), ...
            'PluginName', 'SoftClipOverdrive', ...
            'VendorName', 'CustomDSP', ...
            'VendorVersion', '1.0.0', ...
            'UniqueId', 'SCOD')
    end

    properties (Access = private)
        % Biquad filter coefficients [b0 b1 b2] and [1 a1 a2]
        PreB = [1 0 0]
        PreA = [1 0 0]
        PostB = [1 0 0]
        PostA = [1 0 0]

        % Filter states (2 states x 2 stereo channels)
        PreZ = zeros(2, 2)
        PostZ = zeros(2, 2)

        % Cached sample rate
        SampleRate = 48000
    end

    methods
        function plugin = SoftClipOverdrive()
            updateFilters(plugin);
        end

        function out = process(plugin, in)
            dry = in;

            % 1. Pre-clipping voicing EQ
            [shaped, plugin.PreZ] = filter(plugin.PreB, plugin.PreA, in, plugin.PreZ);

            % 2. Drive gain staging and soft clipping
            if plugin.Voicing
                % MidBoost (Tube Screamer style): stronger mid drive + clean signal feed-forward
                preGain = 1.5 + 28.0 * (plugin.Drive ^ 1.6);
                driven = shaped * preGain;

                % Asymmetric soft saturation
                pos = tanh(driven);
                neg = driven ./ (1 + abs(driven));
                clipped = 0.55 * pos + 0.45 * neg;

                % Blend unclipped shaped signal for pick clarity
                clipped = clipped * 0.65 + 0.35 * tanh(shaped * 1.2);
            else
                % Transparent (Bluesbreaker style): open headroom, symmetric tanh clipping
                preGain = 1.0 + 14.0 * (plugin.Drive ^ 1.5);
                driven = shaped * preGain;
                clipped = tanh(driven) / tanh(max(preGain * 0.35, 1.0));
            end

            % 3. Post-clipping passive tone roll-off (low-pass)
            [wet, plugin.PostZ] = filter(plugin.PostB, plugin.PostA, clipped, plugin.PostZ);

            % 4. Output level and parallel dry/wet blend
            wet = wet * plugin.Level;
            out = (1 - plugin.Mix) * dry + plugin.Mix * wet;
        end

        function reset(plugin)
            plugin.SampleRate = getSampleRate(plugin);
            plugin.PreZ = zeros(2, 2);
            plugin.PostZ = zeros(2, 2);
            updateFilters(plugin);
        end

        function set.Voicing(plugin, val)
            plugin.Voicing = logical(val);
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

            % Pre-clipping filter:
            % false (Transparent) -> gentle high-pass at 90 Hz
            % true (MidBoost) -> peaking boost at 720 Hz
            if plugin.Voicing
                [plugin.PreB, plugin.PreA] = designPeakingEQ(720, 1.1, 7.5, fs);
            else
                [plugin.PreB, plugin.PreA] = designHighPass(90, 0.707, fs);
            end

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