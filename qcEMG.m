function [qcResults, nextBlockNumber] = qcEMG(vhdrFile, tablesFolder, firstBlockNumber, opts)

if nargin < 4 || isempty(opts)
    opts = struct('plot', false);
end

cfg = [];
cfg.dataset = vhdrFile;

% check if the file exist
if exist(cfg.dataset, 'file')
    disp('Existing file');
else
    error('File not found. Check the dataset path');
end

hdr = ft_read_header(cfg.dataset);
disp(['Sampling frequancy: ', num2str(hdr.Fs), 'Hz']);
disp(['Number of channels: ', num2str(hdr.nChans)]);

%% EMG data loading
cfg.channel = {'APB', 'FDI', 'EDC'};
emgData = ft_preprocessing(cfg);
disp(emgData.label);

% check that all required EMG channels are available
requiredChannels = {'APB', 'FDI', 'EDC'};

for ch = 1:length(requiredChannels)
    if ~ismember(requiredChannels{ch}, emgData.label)
        error('Required channel %s not found in the dataset.', requiredChannels{ch});
    end
end

disp('All required EMG channels are available.');

%% Looking for TMS markers
marker = ft_read_event(cfg.dataset);
disp(['Total number of markers: ', num2str(length(marker))]);

% displaying the markers' code
for i = 1:length(marker)
    fprintf('Marker: %d | Type: %s | Value: %s | Sample: %d\n', i, marker(i).type, mat2str(marker(i).value), marker(i).sample);
end

% expected marker configurations
startCodes = {'S10', 'S20'};
tmsCodes = {'S1', 'S3'};
endCode = 'S96';
resetCodes = {'S100', 'S200'};

expectedNTMS = 45;

% normalizing marker values
markerValues = strings(1, length(marker));

for i = 1:length(marker)
    if ~isempty(marker(i).value)
        markerValues(i) = regexprep(upper(strtrim(char(string(marker(i).value)))), '\s+', '');
    end
end

% initializing block structure
blocks = struct('globalBlock', {}, 'startCode', {}, 'tmsCode', {}, 'startSample', {}, 'tmsMarkerSample', {}, 'endSample', {}, 'complete', {});
globalBlockNumber = firstBlockNumber - 1;
activeBlock = 0;

for i = 1:length(marker)
    currentCode = char(markerValues(i));
    currentSample = marker(i).sample;

    % detecting reset markers
    if ismember(currentCode, resetCodes)
        fprintf('\nReset marker detected: %s | Sample: %d\n', currentCode, currentSample);
        if activeBlock > 0
            warning('Block %d interrupted by reset marker and excluded.', blocks(activeBlock).globalBlock);
            blocks(activeBlock) = [];
            globalBlockNumber = globalBlockNumber - 1;
            activeBlock = 0;
        end
        continue;
    end

    % detecting START markers
    if ismember(currentCode, startCodes)
        if activeBlock > 0
            nTMS = length(blocks(activeBlock).tmsMarkerSample);

            if nTMS == expectedNTMS
                warning('Block %d has no END marker but contains 45 TMS markers. It will be processed.', blocks(activeBlock).globalBlock);
                blocks(activeBlock).endSample = currentSample;
                blocks(activeBlock).complete = true;
            else
                warning('Block %d has no END marker before the next START and contains %d/%d TMS markers. It is excluded.', blocks(activeBlock).globalBlock, nTMS, expectedNTMS);
                blocks(activeBlock) = [];
                globalBlockNumber = globalBlockNumber - 1;
            end
            activeBlock = 0;
        end

        % matching START and TMS codes
        if strcmp(currentCode, 'S10')
            currentTMSCode = 'S1';
        else
            currentTMSCode = 'S3';
        end

        globalBlockNumber = globalBlockNumber + 1;

        newBlock.globalBlock = globalBlockNumber;
        newBlock.startCode = currentCode;
        newBlock.tmsCode = currentTMSCode;
        newBlock.startSample = currentSample;
        newBlock.tmsMarkerSample = [];
        newBlock.endSample = NaN;
        newBlock.complete = false;

        blocks(end+1) = newBlock;
        activeBlock = length(blocks);
        continue;
    end

    % detecting TMS markers
    if ismember(currentCode, tmsCodes)
        if activeBlock > 0
            if strcmp(currentCode, blocks(activeBlock).tmsCode)
                blocks(activeBlock).tmsMarkerSample(end+1) = currentSample;
            else
                warning('Unexpected TMS marker %s in block %d.', currentCode, blocks(activeBlock).globalBlock);
            end
        else
            warning('TMS marker %s found outside a block.', currentCode);
        end
        continue;
    end

    % detecting END markers
    if strcmp(currentCode, endCode)
        if activeBlock > 0
            blocks(activeBlock).endSample = currentSample;
            blocks(activeBlock).complete = true;
            activeBlock = 0;
        else
            warning('END marker found without an active block.');
        end
    end
end

% checking for an unfinished block at the end of the recording
if activeBlock > 0
    nTMS = length(blocks(activeBlock).tmsMarkerSample);

    if nTMS == expectedNTMS
        warning('Block %d has no END marker but contains 45 TMS markers. It will be processed.', blocks(activeBlock).globalBlock);
        blocks(activeBlock).endSample = hdr.nSamples;
        blocks(activeBlock).complete = true;
    else
        warning('Block %d has no END marker and contains %d/%d TMS markers. It is excluded.', blocks(activeBlock).globalBlock, nTMS, expectedNTMS);
        blocks(activeBlock) = [];
        globalBlockNumber = globalBlockNumber - 1;
    end
end

%% Block detection summary
nBlocks = length(blocks);

if nBlocks == 0
    error('No blocks were identified.');
end

fprintf('\n========== BLOCK DETECTION SUMMARY ==========\n');
fprintf('Total blocks identified: %d\n', nBlocks);

for b = 1:nBlocks
    nDetected = length(blocks(b).tmsMarkerSample);
    fprintf('\nBlock: %d\n', blocks(b).globalBlock);
    fprintf('START: %s \nTMS: %s \nEND detected: %d\n', blocks(b).startCode, blocks(b).tmsCode, blocks(b).complete);
    fprintf('Expected TMS markers: %d \nDetected: %d\n', expectedNTMS, nDetected);

    if nDetected ~= expectedNTMS
        warning('Block %d: expected %d TMS markers, but found %d.', blocks(b).globalBlock, expectedNTMS, nDetected);
    end

    if nDetected > 0
        tmsTimesBlock = (blocks(b).tmsMarkerSample - 1) / hdr.Fs;
        startTimeBlock = (blocks(b).startSample - 1) / hdr.Fs;
        firstInterval = tmsTimesBlock(1) - startTimeBlock;
        interPulseIntervals = diff(tmsTimesBlock);
        fprintf('From START to first TMS: %.4f s\n', firstInterval);

        if ~isempty(interPulseIntervals)
            % fprintf('Inter-pulse intervals (s): ');
            % fprintf('%.3f ', interPulseIntervals);
            fprintf('\n');
            fprintf('Minimum: %.4f s \nMaximum: %.4f s \nMean: %.4f s\n', min(interPulseIntervals), max(interPulseIntervals), mean(interPulseIntervals));
            abnormalIntervals = find(interPulseIntervals < 4 | interPulseIntervals > 6);
            fprintf('Intervals outside 4-6 s: %d\n', length(abnormalIntervals));

            if ~isempty(abnormalIntervals)
                warning('Block %d has intervals outside the expected 4-6 s range.', blocks(b).globalBlock);
            end
        end
    end
end

fprintf('\n=============================================\n');

allTmsTime = [];
for b = 1:nBlocks
    allTmsTime = [allTmsTime, (blocks(b).tmsMarkerSample - 1) / hdr.Fs];
end

%% Signal visualization with TMS positions
if opts.plot
    figure('Name', 'Original EMG + TMS Markers', 'NumberTitle', 'off');

    % APB
    subplot(3,1,1);
    plot(emgData.time{1}, emgData.trial{1}(1,:));
    hold on;
    xline(allTmsTime, 'y');
    hold off;
    title('APB');
    ylabel('Amplitude');
    xlabel('Time (s)');

    % FDI
    subplot(3,1,2);
    plot(emgData.time{1}, emgData.trial{1}(2,:));
    hold on;
    xline(allTmsTime, 'y');
    hold off;
    title('FDI');
    ylabel('Amplitude');
    xlabel('Time (s)');

    % EDC
    subplot(3,1,3);
    plot(emgData.time{1}, emgData.trial{1}(3,:));
    hold on;
    xline(allTmsTime, 'y');
    hold off;
    title('EDC');
    ylabel('Amplitude');
    xlabel('Time (s)');

    sgtitle('Original EMG signal');
end

%% Downsampling
cfgResample = [];
cfgResample.resamplefs = 1000;

emgResampled = ft_resampledata(cfgResample, emgData);
disp(['New sampling frequency: ', num2str(emgResampled.fsample), ' Hz']);

%% Visual comparison original vs resampled signal - ok if they overlap
if opts.plot
    figure('Name', 'Original vs Resampled EMG', 'NumberTitle', 'off');

    % APB
    subplot(3,1,1);
    plot(emgData.time{1}, emgData.trial{1}(1,:));
    hold on;
    plot(emgResampled.time{1}, emgResampled.trial{1}(1,:));
    % xlim([20 21]);
    hold off;
    legend('Original (5000 Hz)', 'Resampled (1000 Hz)');
    title('APB');
    ylabel('Amplitude');
    xlabel('Time (s)');

    % FDI
    subplot(3,1,2);
    plot(emgData.time{1}, emgData.trial{1}(2,:));
    hold on;
    plot(emgResampled.time{1}, emgResampled.trial{1}(2,:));
    % xlim([20 21]);
    hold off;
    legend('Original (5000 Hz)', 'Resampled (1000 Hz)');
    title('FDI');
    ylabel('Amplitude');
    xlabel('Time (s)');

    % EDC
    subplot(3,1,3);
    plot(emgData.time{1}, emgData.trial{1}(3,:));
    hold on;
    plot(emgResampled.time{1}, emgResampled.trial{1}(3,:));
    % xlim([20 21]);
    hold off;
    legend('Original (5000 Hz)', 'Resampled (1000 Hz)');
    title('EDC');
    ylabel('Amplitude');
    xlabel('Time (s)');

    sgtitle('Original vs Resampled EMG');
end

%% Notch filter
cfgNotch = [];
cfgNotch.dftfilter = 'yes';
cfgNotch.dftfreq = 50;

emgNotch = ft_preprocessing(cfgNotch, emgResampled);

%% Notch filtered signal visualization
if opts.plot
    figure('Name', 'Notch Filtered EMG', 'NumberTitle', 'off');

    % APB
    subplot(3,1,1);
    plot(emgNotch.time{1}, emgNotch.trial{1}(1,:));
    % xlim([20 21]);
    title('APB');
    ylabel('Amplitude');
    xlabel('Time (s)');

    % FDI
    subplot(3,1,2);
    plot(emgNotch.time{1}, emgNotch.trial{1}(2,:));
    % xlim([20 21]);
    title('FDI');
    ylabel('Amplitude');
    xlabel('Time (s)');

    % EDC
    subplot(3,1,3);
    plot(emgNotch.time{1}, emgNotch.trial{1}(3,:));
    % xlim([20 21]);
    title('EDC');
    ylabel('Amplitude');
    xlabel('Time (s)');

    sgtitle('Notch Filtered EMG');
end

%% High-pass filter
cfgHP = [];
cfgHP.hpfilter = 'yes';
cfgHP.hpfreq = 30;

emgHigh = ft_preprocessing(cfgHP, emgNotch);

% High-pass filtered signal visualization
if opts.plot
    figure('Name', 'High-pass Filtered EMG', 'NumberTitle', 'off');

    % APB
    subplot(3,1,1);
    plot(emgHigh.time{1}, emgHigh.trial{1}(1,:));
    % xlim([20 21]);
    title('APB');
    ylabel('Amplitude');
    xlabel('Time (s)');

    % FDI
    subplot(3,1,2);
    plot(emgHigh.time{1}, emgHigh.trial{1}(2,:));
    % xlim([20 21]);
    title('FDI');
    ylabel('Amplitude');
    xlabel('Time (s)');

    % EDC
    subplot(3,1,3);
    plot(emgHigh.time{1}, emgHigh.trial{1}(3,:));
    % xlim([20 21]);
    title('EDC');
    ylabel('Amplitude');
    xlabel('Time (s)');

    sgtitle('High-pass Filtered EMG');
end

%% Teager-Kaiser Energy Operator
emgTKEO = emgHigh;

for ch = 1:length(emgHigh.label)
    x = emgHigh.trial{1}(ch, :);
    emgTKEO.trial{1}(ch, :) = [0, x(2:end-1).^2 - x(1:end-2).*x(3:end), 0];
end

%% TKEO processed signal visualization
if opts.plot
    figure('Name', 'TKEO processed EMG', 'NumberTitle', 'off');

    % APB
    subplot(3,1,1);
    plot(emgTKEO.time{1}, emgTKEO.trial{1}(1,:));
    % xlim([20 21]);
    title('APB');
    ylabel('Amplitude');
    xlabel('Time (s)');

    % FDI
    subplot(3,1,2);
    plot(emgTKEO.time{1}, emgTKEO.trial{1}(2,:));
    % xlim([20 21]);
    title('FDI');
    ylabel('Amplitude');
    xlabel('Time (s)');

    % EDC
    subplot(3,1,3);
    plot(emgTKEO.time{1}, emgTKEO.trial{1}(3,:));
    % xlim([20 21]);
    title('EDC');
    ylabel('Amplitude');
    xlabel('Time (s)');

    sgtitle('TKEO Processed EMG');
end

%% Rectification
emgRect = emgTKEO;

for ch = 1:length(emgTKEO.label)
    emgRect.trial{1}(ch, :) = abs(emgTKEO.trial{1}(ch, :));
end

%% Rectified signal visualization
if opts.plot
    figure('Name', 'Rectified EMG', 'NumberTitle', 'off');

    % APB
    subplot(3,1,1);
    plot(emgRect.time{1}, emgRect.trial{1}(1,:));
    % xlim([20 21]);
    title('APB');
    ylabel('Amplitude');
    xlabel('Time (s)');

    % FDI
    subplot(3,1,2);
    plot(emgRect.time{1}, emgRect.trial{1}(2,:));
    % xlim([20 21]);
    title('FDI');
    ylabel('Amplitude');
    xlabel('Time (s)');

    % EDC
    subplot(3,1,3);
    plot(emgRect.time{1}, emgRect.trial{1}(3,:));
    % xlim([20 21]);
    title('EDC');
    ylabel('Amplitude');
    xlabel('Time (s)');

    sgtitle('Rectified EMG');
end

%% Low-pass filter
cfgLP = [];
cfgLP.lpfilter = 'yes';
cfgLP.lpfreq = 50;

emgLow = ft_preprocessing(cfgLP, emgRect);

%% Low-pass filtered signal visualization
if opts.plot
    figure('Name', 'Low-pass Filtered EMG', 'NumberTitle', 'off');

    % APB
    subplot(3,1,1);
    plot(emgLow.time{1}, emgLow.trial{1}(1,:));
    % xlim([20 21]);
    title('APB');
    ylabel('Amplitude');
    xlabel('Time (s)');

    % FDI
    subplot(3,1,2);
    plot(emgLow.time{1}, emgLow.trial{1}(2,:));
    % xlim([20 21]);
    title('FDI');
    ylabel('Amplitude');
    xlabel('Time (s)');

    % EDC
    subplot(3,1,3);
    plot(emgLow.time{1}, emgLow.trial{1}(3,:));
    % xlim([20 21]);
    title('EDC');
    ylabel('Amplitude');
    xlabel('Time (s)');

    sgtitle('Low-pass Filtered EMG');
end

%% EMG QC for each block
fs = emgLow.fsample;
timeAxis = emgLow.time{1};

% Initializing structure to store results for each block
qcResults = struct();
resultIndex = 0;

for b = 1:nBlocks
    fprintf('\n========== PROCESSING BLOCK %d/%d ==========\n', b, nBlocks);

    % extracting marker positions for the current block
    tmsMarkerSample = blocks(b).tmsMarkerSample;
    startSample = blocks(b).startSample;
    endSample = blocks(b).endSample;

    if isempty(tmsMarkerSample)
        warning('Block %d has no TMS markers. Skipping QC.', b);
        continue;
    end

    resultIndex = resultIndex + 1;

    % converting marker positions into seconds
    tmsTime = (tmsMarkerSample - 1) / hdr.Fs;
    startTime = (startSample - 1) / hdr.Fs;

    if ~isnan(endSample)
        endTime = (endSample - 1) / hdr.Fs;
    else
        endTime = NaN;
    end

    %% Marker positions in processed signal
    disp(['First value of the time axis: ', num2str(timeAxis(1)), ' s']);
    disp(['Length of the signal: ', num2str(length(timeAxis)), ' samples']);

    % index of the sample closest to each TMS pulse
    tmsIdx = zeros(1, length(tmsTime));
    for i = 1:length(tmsTime)
        [~, tmsIdx(i)] = min(abs(timeAxis - tmsTime(i)));
    end

    % index of the first marker
    [~, startIdx] = min(abs(timeAxis - startTime));

    % check how far the chosen sample is from the real marker time
    maxError = max(abs(timeAxis(tmsIdx) - tmsTime));
    disp(['Maximum timing error: ', num2str(maxError * 1000), ' ms']);

    %% HODGES AND BUI ALGORITHM IMPLEMENTATION
    %% Extracting pre-TMS windows
    % window durations in seconds
    baselineDuration = 1;
    analysisDuration = 2;
    MEPoffset = 0.1;            % 100 ms after the previous TMS

    % converting durations into samples
    baselineSamples = baselineDuration * fs;
    analysisSamples = analysisDuration * fs;
    mepSamples = MEPoffset * fs;
    nTMS = length(tmsIdx);

    baselineWindows = cell(1, nTMS);
    analysisWindows = cell(1, nTMS);

    validWindows = false(1, nTMS);

    baselineMean = zeros(nTMS, length(emgLow.label));
    baselineSD = zeros(nTMS, length(emgLow.label));

    for i = 1:nTMS
        % baseline starting point
        if i == 1
            baselineStart = startIdx;
        else
            baselineStart = tmsIdx(i-1) + mepSamples;
        end
        % baseline ending point
        baselineEnd = baselineStart + baselineSamples - 1;

        % defining analysis window
        analysisEnd = tmsIdx(i) - round(0.1 * fs) - 1;          % analysisEnd = tmsIdx(i) - 1 to end at 0 (TMS)
        analysisStart = analysisEnd - analysisSamples + 1;

        % check if both windows are available
        condition = baselineStart >= 1 && ...
            baselineEnd <= size(emgLow.trial{1}, 2) && ...
            baselineEnd < analysisStart && ...
            analysisStart >= 1 && ...
            analysisEnd >= analysisStart && ...
            analysisEnd <= size(emgLow.trial{1}, 2);

        if condition
            baselineWindows{i} = emgLow.trial{1}(:, baselineStart:baselineEnd);
            analysisWindows{i} = emgLow.trial{1}(:, analysisStart:analysisEnd);
            validWindows(i) = true;

            % calculating baseline statistics for each channel
            for ch = 1:length(emgLow.label)
                baselineMean(i, ch) = mean(baselineWindows{i}(ch, :));
                baselineSD(i, ch) = std(baselineWindows{i}(ch, :));
            end
        else
            warning('Baseline or analysis window %d is invalid.', i);
        end
    end

    %% Baseline quality check
    for i = 1:nTMS
        if validWindows(i)
            % check for zero or non-finite baseline standard deviations
            if any(~isfinite(baselineSD(i, :))) || any(baselineSD(i, :) <= eps)
                warning('Invalid baseline standard deviation in trial %d.', i);
                validWindows(i) = false;
                baselineWindows{i} = [];
                analysisWindows{i} = [];
            end
        end
    end

    fprintf('Valid trials: %d/%d\n', sum(validWindows), nTMS);

    %% Sliding Window
    windowDuration = 0.025;
    stepDuration = 0.001;
    h = 6;

    % converting durations into samples
    windowSamples = round(windowDuration * fs);
    stepSamples = round(stepDuration * fs);

    % checking that durations correspond to integer sample counts
    if abs(windowDuration * fs - windowSamples) > eps || abs(stepDuration * fs - stepSamples) > eps
        error('Window durations cannot be represented as integer samples.');
    end

    % checking that the sliding window fits inside the analysis window
    if windowSamples > analysisSamples
        error('Sliding window is longer than the analysis window.');
    end

    % calculating the number of sliding windows
    nWindows = floor((analysisSamples - windowSamples) / stepSamples) + 1;

    gValues = cell(1, nTMS);

    for i = 1:nTMS
        if validWindows(i)
            % initializing gValues matrix
            gValues{i} = zeros(nWindows, length(emgLow.label));

            for k = 1:nWindows
                % sliding window indices
                windowStart = (k - 1) * stepSamples + 1;
                windowEnd = windowStart + windowSamples - 1;

                % extracting current sliding window
                currentWindow = analysisWindows{i}(:, windowStart:windowEnd);
                windowMean = mean(currentWindow, 2);                             % mean amplitude for each channel
                gValues{i}(k, :) = (windowMean' - baselineMean(i, :)) ./ baselineSD(i, :);
            end
        end
    end

    %% Activation classification and trial rejection
    % FDI channel
    fdiCh = find(strcmp(emgLow.label, 'FDI'));

    if numel(fdiCh) ~= 1
        error('Expected exactly one FDI channel.');
    end

    % Time axis relative to the upcoming TMS pulse
    windowTime = (0:nWindows-1) * stepDuration + windowDuration/2 - analysisDuration - MEPoffset;

    % rejection vector
    rejection = nan(1, nTMS);

    % classifying trials based on FDI activity
    for i = 1:nTMS
        if validWindows(i)
            % activation windows in FDI
            activationFDI = gValues{i}(:, fdiCh) > h;
            rejection(i) = any(activationFDI);                % reject the trial if at least one window exceeds threshold
        end
    end

    % counting rejected and accepted trials
    rejected = sum(rejection == 1);
    accepted = sum(rejection == 0);

    fprintf('Rejected trials: %d\n', rejected);
    fprintf('Accepted trials: %d\n', accepted);

    %% Trial summary
    maxG_FDI = nan(nTMS, 1);
    nActiveWindows_FDI = zeros(nTMS, 1);
    nWindows_FDI = zeros(nTMS, 1);
    trialStatus = strings(nTMS, 1);

    for i = 1:nTMS
        if ~validWindows(i)
            trialStatus(i) = "Invalid";
        else
            currentG = gValues{i}(:, fdiCh); 
            % maximum g-value
            maxG_FDI(i) = max(currentG);
            % number of windows exceeding the threshold
            nActiveWindows_FDI(i) = sum(currentG > h);
            % total number of evaluated windows
            nWindows_FDI(i) = length(currentG);

            % Trial classification
            if rejection(i)
                trialStatus(i) = "Rejected";
            else
                trialStatus(i) = "Accepted";
            end
        end
    end

    % Plot rejected trials
    if opts.plot
        for i = 1:nTMS
            if trialStatus(i) == "Rejected"
                figure('Name', ['Rejected Trial ', num2str(i)], 'NumberTitle', 'off');
                plot(windowTime, gValues{i}(:, fdiCh), 'b');
                hold on;
                yline(h, 'r--', ['Threshold (G = ', num2str(h), ')']);
                yline(0, 'k:');
                hold off;
                title(['Rejected Trial ', num2str(i), ' - Max G = ', num2str(maxG_FDI(i), '%.2f')]);
                xlabel('Time relative to TMS (s)');
                ylabel('G-value');
                xlim([-2.1 -0.1]);
            end
        end
    end

    %% General QC summary
    valid = sum(validWindows);
    invalid = nTMS - valid;

    rejected = sum(rejection == 1);
    accepted = sum(rejection == 0);

    fprintf('\n========== EMG QC SUMMARY ==========\n');
    fprintf('Total TMS pulses: %d\n', nTMS);
    fprintf('Valid trials: %d\n', valid);
    fprintf('Invalid trials: %d\n', invalid);
    fprintf('Rejected trials: %d\n', rejected);
    fprintf('Accepted trials: %d\n', accepted);

    if valid > 0
        fprintf('Rejected trials (%% of valid): %.2f%%\n', 100 * rejected / valid);
        fprintf('Accepted trials (%% of valid): %.2f%%\n', 100 * accepted / valid);
    end
    fprintf('====================================\n');

    % Store results for the current block
    qcResults(resultIndex).globalBlock = blocks(b).globalBlock;

    qcResults(resultIndex).nTMS = nTMS;
    qcResults(resultIndex).valid = valid;
    qcResults(resultIndex).invalid = invalid;
    qcResults(resultIndex).rejected = rejected;
    qcResults(resultIndex).accepted = accepted;

    if valid > 0
        qcResults(resultIndex).rejectedPercentage = 100 * rejected / valid;
        qcResults(resultIndex).acceptedPercentage = 100 * accepted / valid;
    else
        qcResults(resultIndex).rejectedPercentage = NaN;
        qcResults(resultIndex).acceptedPercentage = NaN;
    end

    qcResults(resultIndex).validWindows = validWindows;
    qcResults(resultIndex).rejection = rejection;
    qcResults(resultIndex).maxG_FDI = maxG_FDI;
    qcResults(resultIndex).nActiveWindows_FDI = nActiveWindows_FDI;
    qcResults(resultIndex).nWindows_FDI = nWindows_FDI;
    qcResults(resultIndex).trialStatus = trialStatus;

end

nextBlockNumber = globalBlockNumber + 1;