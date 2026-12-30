classdef Reverb < audioPlugin
    % Reverb Algorithmic stereo reverb VST3 with pre-delay, decay, damping, and voicing.
    % Room (false): tighter, more intimate reflections with quicker decay scaling.
    % Hall (true): wider, longer tail with smoother diffusion and gentler damping.

    properties
        Voicing = false
        PreDelay = 20.0
        Decay = 0.65
        Damping = 4200
        Mix = 0.35
    end

    properties (Constant)
        PluginInterface = audioPluginInterface( ...
            audioPluginParameter('Voicing', ...
                'DisplayName', 'Voicing (Room / Hall)', ...
                'Mapping', {'enum', 'Room', 'Hall'}, ...
                'Style', 'dropdown', ...
                'Layout', [2, 1], ...
                'DisplayNameLocation', 'above'), ...
            audioPluginParameter('PreDelay', ...
                'DisplayName', 'Pre-Delay', ...
                'Label', 'ms', ...
                'Mapping', {'lin', 0.0, 100.0}, ...
                'Style', 'rotaryknob', ...
                'Layout', [4, 1], ...
                'DisplayNameLocation', 'below'), ...
            audioPluginParameter('Decay', ...
                'DisplayName', 'Decay', ...
                'Mapping', {'lin', 0.05, 0.92}, ...
                'Style', 'rotaryknob', ...
                'Layout', [4, 2], ...
                'DisplayNameLocation', 'below'), ...
            audioPluginParameter('Damping', ...
                'DisplayName', 'Damping', ...
                'Label', 'Hz', ...
                'Mapping', {'log', 1200.0, 10000.0}, ...
                'Style', 'rotaryknob', ...
                'Layout', [4, 3], ...
                'DisplayNameLocation', 'below'), ...
            audioPluginParameter('Mix', ...
                'DisplayName', 'Dry/Wet Mix', ...
                'Mapping', {'lin', 0.0, 1.0}, ...
                'Style', 'rotaryknob', ...
                'Layout', [4, 4], ...
                'DisplayNameLocation', 'below'), ...
            audioPluginGridLayout( ...
                'RowHeight', [24, 32, 16, 110, 24], ...
                'ColumnWidth', [140, 140, 140, 140], ...
                'RowSpacing', 8, ...
                'ColumnSpacing', 12, ...
                'Padding', [14, 14, 14, 14]), ...
            'PluginName', 'Reverb', ...
            'VendorName', 'CustomDSP', ...
            'VendorVersion', '1.0.0', ...
            'UniqueId', 'RVRB')
    end

    properties (Access = private)
        % Fixed pre-delay buffer sized for up to 120 ms at 192 kHz
        PreBuf = zeros(23040, 2)
        PreWriteIdx = 1

        % Four parallel delay/feedback tank lines (fixed size for up to 192 kHz)
        TankBuf = zeros(16384, 4)
        TankWriteIdx = [1, 1, 1, 1]
        TankLpState = zeros(1, 4)

        % Two series Schroeder all-pass diffuser buffers
        Ap1Buf = zeros(4096, 2)
        Ap1WriteIdx = 1
        Ap2Buf = zeros(4096, 2)
        Ap2WriteIdx = 1

        % High-frequency damping filter on reverb tail
        DampB = [1 0 0]
        DampA = [1 0 0]
        DampZ = zeros(2, 2)

        SampleRate = 48000
    end

    methods
        function plugin = Reverb()
            updateDampFilter(plugin);
        end

        function out = process(plugin, in)
            numSamples = size(in, 1);
            numChans = size(in, 2);
            fs = plugin.SampleRate;

            preBufLen = size(plugin.PreBuf, 1);
            preDelaySamples = round((plugin.PreDelay / 1000) * fs);
            preDelaySamples = min(max(preDelaySamples, 0), preBufLen - 2);

            % Mono-summed excitation for tank (preserves stereo via dual-channel post-diffusion)
            if numChans >= 2
                monoIn = 0.5 * (in(:, 1) + in(:, 2));
            else
                monoIn = in(:, 1);
            end

            % 1. Pre-delay stage
            preOut = zeros(numSamples, 1);
            pBuf = plugin.PreBuf(:, 1);
            pwIdx = plugin.PreWriteIdx;

            for n = 1:numSamples
                pBuf(pwIdx) = monoIn(n);
                rIdx = pwIdx - preDelaySamples;
                if rIdx < 1
                    rIdx = rIdx + preBufLen;
                end
                preOut(n) = pBuf(rIdx);

                pwIdx = pwIdx + 1;
                if pwIdx > preBufLen
                    pwIdx = 1;
                end
            end
            plugin.PreBuf(:, 1) = pBuf;
            plugin.PreWriteIdx = pwIdx;

            % 2. Four parallel comb/feedback lines with internal low-pass damping
            tankLen = size(plugin.TankBuf, 1);
            if plugin.Voicing
                % Hall spacing (~29.7 ms to ~46.1 ms scaled to fs)
                baseMs = [29.7, 37.1, 41.1, 46.1];
                fbScale = 0.94;
            else
                % Room spacing (~19.1 ms to ~27.3 ms scaled to fs)
                baseMs = [19.1, 22.3, 25.1, 27.3];
                fbScale = 0.84;
            end

            delays = max(16, min(tankLen - 4, round((baseMs / 1000) * fs)));
            fbGain = min(0.92, plugin.Decay * fbScale);
            lpCoeff = min(max(1 - exp(-2 * pi * min(plugin.Damping, 0.45 * fs) / fs), 0.02), 0.95);

            tBuf = plugin.TankBuf;
            twIdx = plugin.TankWriteIdx;
            lpState = plugin.TankLpState;
            tankMix = zeros(numSamples, 1);

            for n = 1:numSamples
                x = preOut(n);
                sumLines = 0;
                for k = 1:4
                    d = delays(k);
                    idx = twIdx(k);
                    rIdx = idx - d;
                    if rIdx < 1
                        rIdx = rIdx + tankLen;
                    end

                    delayed = tBuf(rIdx, k);
                    lpState(k) = lpState(k) + lpCoeff * (delayed - lpState(k));
                    tBuf(idx, k) = x + fbGain * lpState(k);

                    if mod(k, 2) == 1
                        sumLines = sumLines + delayed;
                    else
                        sumLines = sumLines - delayed;
                    end

                    idx = idx + 1;
                    if idx > tankLen
                        idx = 1;
                    end
                    twIdx(k) = idx;
                end
                tankMix(n) = 0.25 * sumLines;
            end

            plugin.TankBuf = tBuf;
            plugin.TankWriteIdx = twIdx;
            plugin.TankLpState = lpState;

            % 3. Series Schroeder all-pass diffusion
            ap1Len = size(plugin.Ap1Buf, 1);
            ap2Len = size(plugin.Ap2Buf, 1);
            d1 = max(8, min(ap1Len - 4, round(0.0050 * fs)));
            d2 = max(8, min(ap2Len - 4, round(0.0017 * fs)));
            gAp = 0.65;

            ap1 = plugin.Ap1Buf(:, 1);
            ap2 = plugin.Ap2Buf(:, 1);
            w1 = plugin.Ap1WriteIdx;
            w2 = plugin.Ap2WriteIdx;
            diffused = zeros(numSamples, 1);

            for n = 1:numSamples
                x1 = tankMix(n);
                r1 = w1 - d1;
                if r1 < 1, r1 = r1 + ap1Len; end
                v1 = x1 - gAp * ap1(r1);
                y1 = gAp * v1 + ap1(r1);
                ap1(w1) = v1;
                w1 = w1 + 1;
                if w1 > ap1Len, w1 = 1; end

                r2 = w2 - d2;
                if r2 < 1, r2 = r2 + ap2Len; end
                v2 = y1 - gAp * ap2(r2);
                y2 = gAp * v2 + ap2(r2);
                ap2(w2) = v2;
                w2 = w2 + 1;
                if w2 > ap2Len, w2 = 1; end

                diffused(n) = y2;
            end

            plugin.Ap1Buf(:, 1) = ap1;
            plugin.Ap2Buf(:, 1) = ap2;
            plugin.Ap1WriteIdx = w1;
            plugin.Ap2WriteIdx = w2;

            % 4. Stereo expansion and tail high-frequency damping
            if numChans >= 2
                wetStereo = [diffused, -diffused];
            else
                wetStereo = diffused;
            end

            [wet, plugin.DampZ] = filter(plugin.DampB, plugin.DampA, wetStereo, plugin.DampZ);

            out = (1.0 - plugin.Mix) * in + plugin.Mix * wet;
        end

        function reset(plugin)
            plugin.SampleRate = getSampleRate(plugin);
            plugin.PreBuf = zeros(size(plugin.PreBuf));
            plugin.PreWriteIdx = 1;
            plugin.TankBuf = zeros(size(plugin.TankBuf));
            plugin.TankWriteIdx = [1, 1, 1, 1];
            plugin.TankLpState = zeros(1, 4);
            plugin.Ap1Buf = zeros(size(plugin.Ap1Buf));
            plugin.Ap1WriteIdx = 1;
            plugin.Ap2Buf = zeros(size(plugin.Ap2Buf));
            plugin.Ap2WriteIdx = 1;
            plugin.DampZ = zeros(2, 2);
            updateDampFilter(plugin);
        end

        function set.Voicing(plugin, val)
            plugin.Voicing = logical(val);
        end

        function set.Damping(plugin, val)
            plugin.Damping = val;
            updateDampFilter(plugin);
        end
    end

    methods (Access = private)
        function updateDampFilter(plugin)
            fs = plugin.SampleRate;
            [plugin.DampB, plugin.DampA] = designLowPass(plugin.Damping, 0.707, fs);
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