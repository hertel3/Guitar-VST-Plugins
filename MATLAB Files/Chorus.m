classdef Chorus < audioPlugin
    % Chorus Modulated short-delay guitar chorus effect.
    % Analog (false): warmer high-frequency roll-off on the wet delay path.
    % Bright (true): clearer top-end shimmer with lighter high-frequency damping.

    properties
        Voicing = false
        Rate = 1.2
        Depth = 0.55
        CenterDelay = 16.0
        Mix = 0.50
        Volume = 1.00
    end

    properties (Constant)
        PluginInterface = audioPluginInterface( ...
            audioPluginParameter('Voicing', ...
                'DisplayName', 'Voicing (Ana:Warm / Brt:Clr)', ...
                'Mapping', {'enum', 'Analog', 'Bright'}, ...
                'Style', 'dropdown', ...
                'Layout', [2, 1], ...
                'DisplayNameLocation', 'above'), ...
            audioPluginParameter('Rate', ...
                'DisplayName', 'Rate', ...
                'Label', 'Hz', ...
                'Mapping', {'log', 0.1, 6.0}, ...
                'Style', 'rotaryknob', ...
                'Layout', [4, 1], ...
                'DisplayNameLocation', 'below'), ...
            audioPluginParameter('Depth', ...
                'DisplayName', 'Depth', ...
                'Mapping', {'lin', 0, 1}, ...
                'Style', 'rotaryknob', ...
                'Layout', [4, 2], ...
                'DisplayNameLocation', 'below'), ...
            audioPluginParameter('CenterDelay', ...
                'DisplayName', 'Delay', ...
                'Label', 'ms', ...
                'Mapping', {'lin', 5.0, 30.0}, ...
                'Style', 'rotaryknob', ...
                'Layout', [4, 3], ...
                'DisplayNameLocation', 'below'), ...
            audioPluginParameter('Mix', ...
                'DisplayName', 'Dry/Wet Mix', ...
                'Mapping', {'lin', 0, 1}, ...
                'Style', 'rotaryknob', ...
                'Layout', [4, 4], ...
                'DisplayNameLocation', 'below'), ...
            audioPluginParameter('Volume', ...
                'DisplayName', 'Volume', ...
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
            'PluginName', 'Chorus', ...
            'VendorName', 'CustomDSP', ...
            'VendorVersion', '1.0.0', ...
            'UniqueId', 'CHRS')
    end

    properties (Access = private)
        % Circular delay buffer sized for up to ~60 ms at 192 kHz (12000 samples x 2 channels)
        DelayBuf = zeros(12000, 2)
        WriteIdx = 1

        % Biquad damping filter on the wet chorus voice
        DampB = [1 0 0]
        DampA = [1 0 0]
        DampZ = zeros(2, 2)

        % LFO phase (radians) and cached sample rate
        Phase = 0
        SampleRate = 48000
    end

    methods
        function plugin = Chorus()
            updateDampFilter(plugin);
        end

        function out = process(plugin, in)
            numSamples = size(in, 1);
            numChans = size(in, 2);
            bufLen = size(plugin.DelayBuf, 1);

            wetRaw = zeros(numSamples, numChans);
            fs = plugin.SampleRate;
            phaseInc = 2 * pi * plugin.Rate / fs;
            phase = plugin.Phase;
            wIdx = plugin.WriteIdx;

            % Base delay in samples and modulation excursion (up to +/- 6 ms)
            baseDelaySamples = (plugin.CenterDelay / 1000) * fs;
            modExcursion = plugin.Depth * 0.006 * fs;

            for n = 1:numSamples
                lfo = sin(phase);

                for ch = 1:numChans
                    % Write current input sample into circular buffer
                    plugin.DelayBuf(wIdx, ch) = in(n, ch);

                    % Slight channel offset for stereo width when stereo input is present
                    if ch == 2
                        chanLfo = sin(phase + pi/2);
                    else
                        chanLfo = lfo;
                    end

                    delaySamples = baseDelaySamples + modExcursion * chanLfo;
                    delaySamples = min(max(delaySamples, 1.0), bufLen - 2.0);

                    % Wrap read position safely in [1, bufLen] and interpolate
                    readPos = wIdx - delaySamples;
                    readPos = mod(readPos - 1, bufLen) + 1;

                    idx0 = min(max(floor(readPos), 1), bufLen);
                    frac = readPos - floor(readPos);
                    idx1 = idx0 + 1;
                    if idx1 > bufLen
                        idx1 = 1;
                    end

                    wetRaw(n, ch) = (1 - frac) * plugin.DelayBuf(idx0, ch) + ...
                                    frac * plugin.DelayBuf(idx1, ch);
                end

                wIdx = wIdx + 1;
                if wIdx > bufLen
                    wIdx = 1;
                end

                phase = phase + phaseInc;
                if phase >= 2 * pi
                    phase = phase - 2 * pi;
                end
            end

            plugin.WriteIdx = wIdx;
            plugin.Phase = phase;

            % Filter wet voice for Analog vs. Bright character
            [wet, plugin.DampZ] = filter(plugin.DampB, plugin.DampA, wetRaw, plugin.DampZ);

            blended = (1 - plugin.Mix) * in + plugin.Mix * wet;
            out = blended * plugin.Volume;
        end

        function reset(plugin)
            plugin.SampleRate = getSampleRate(plugin);
            plugin.DelayBuf = zeros(size(plugin.DelayBuf));
            plugin.WriteIdx = 1;
            plugin.DampZ = zeros(2, 2);
            plugin.Phase = 0;
            updateDampFilter(plugin);
        end

        function set.Voicing(plugin, val)
            plugin.Voicing = logical(val);
            updateDampFilter(plugin);
        end
    end

    methods (Access = private)
        function updateDampFilter(plugin)
            fs = plugin.SampleRate;
            if plugin.Voicing
                % Bright: gentle roll-off around 5.5 kHz
                [plugin.DampB, plugin.DampA] = designLowPass(5500, 0.707, fs);
            else
                % Analog: warmer BBD-style roll-off around 2.8 kHz
                [plugin.DampB, plugin.DampA] = designLowPass(2800, 0.707, fs);
            end
        end
    end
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