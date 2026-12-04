clc;
clear;
close all;

ft_defaults;

subjFolder   = "E:\DataT4TE\BEL_S15\BEL_S15_EEG";
tablesFolder = 'D:\T4TE datas\Tables';
expectedNTMS = 45;
[~, subjectName] = fileparts(subjFolder);
subjectMatch = regexp(subjectName, 'S\d+', 'match', 'once');

if isempty(subjectMatch)
    error('Could not identify the subject code from the subject folder.');
end

subjectName = subjectMatch;

% Find all EXP files in the subject folder
files = dir(fullfile(subjFolder, '*_EXP*.vhdr'));

if isempty(files)
    error('No EXP files found in the subject folder.');
end

% Identify original EXP numbers
originalExpNum = zeros(numel(files), 1);
isUnnumbered = false(numel(files), 1);

for k = 1:numel(files)
    tok = regexp(files(k).name, '_EXP_(\d+)\.vhdr$', 'tokens', 'once');
    if isempty(tok)
        if ~isempty(regexp(files(k).name, '_EXP\.vhdr$', 'once'))
            isUnnumbered(k) = true;
        else
            error('Could not identify EXP number in file: %s', files(k).name);
        end
    else
        originalExpNum(k) = str2double(tok{1});
    end
end

% sorting numbered EXP files
numberedIdx = find(~isUnnumbered);
[~, order] = sort(originalExpNum(numberedIdx));
numberedIdx = numberedIdx(order);

% If present, place the unnumbered EXP file as first
unnumberedIdx = find(isUnnumbered);

if numel(unnumberedIdx) > 1
    error('More than one unnumbered EXP file found.');
end

orderedIdx = [unnumberedIdx; numberedIdx];

files = files(orderedIdx);

% Assign sequential EXP numbers
expNum = (1:numel(files))';

% run the QC on every file
failed = {};
allResults = cell(numel(files), 1);

nextBlockNumber = 1;

for k = 1:numel(files)
    vhdrFile = fullfile(files(k).folder, files(k).name);
    fprintf('\n<<<<<< File %d/%d: %s >>>>>>\n', k, numel(files), files(k).name);
    try
        [qcResults, nextBlockNumber] = qcEMG(vhdrFile, tablesFolder, nextBlockNumber);
        allResults{k} = struct('expNum', expNum(k), 'blocks', qcResults);
    catch ME
        warning('File %s failed: %s', files(k).name, ME.message);
        failed{end+1} = files(k).name;
    end
end

if ~isempty(failed)
    fprintf('\nFiles not processed:\n');
    fprintf('  %s\n', failed{:});
end


%% Export QC results
% export even if some EXP files failed
if any(~cellfun(@isempty, allResults))
    % creating tables folder if it does not exist
    if ~exist(tablesFolder, 'dir')
        mkdir(tablesFolder);
    end

    %% Collect trial details and calculate subject totals
    detailTables = {};
    subjectNotes = {};
    totalTrials = 0;
    validTrials = 0;
    invalidTrials = 0;
    rejectedTrials = 0;
    acceptedTrials = 0;

    for k = 1:numel(allResults)
        if isempty(allResults{k})
            continue;
        end

        expNumCurrent = allResults{k}.expNum;
        blocks = allResults{k}.blocks;

        for b = 1:numel(blocks)
            % retrieve trial-level FDI information
            nTrials = blocks(b).nTMS;
            status = blocks(b).trialStatus(:);
            maxG = blocks(b).maxG_FDI(:);
            % check that trial-level vectors have the same length
            if numel(maxG) ~= nTrials
                error('Inconsistent trial-level results in EXP %d, block %d.', expNumCurrent, b);
            end

            % count trial classifications
            nRejected = sum(status == "Rejected");
            nAccepted = sum(status == "Accepted");
            nInvalid = sum(status == "Invalid");

            totalTrials = totalTrials + nTrials;
            rejectedTrials = rejectedTrials + nRejected;
            acceptedTrials = acceptedTrials + nAccepted;
            invalidTrials = invalidTrials + nInvalid;

            % Create trial details table for this block
            % note on the first row of the block if there are blocks with an unexpected number of trials
            blockNote = strings(nTrials, 1);
            if nTrials ~= expectedNTMS
                blockNote(1) = sprintf('Block %d has %d TMS markers', blocks(b).globalBlock, nTrials);
                subjectNotes{end+1} = char(blockNote(1));
            end
            blockTable = table( ...
                repmat(expNumCurrent, nTrials, 1), ...
                repmat(blocks(b).globalBlock, nTrials, 1), ...
                repmat(nTrials, nTrials, 1), ...
                (1:nTrials)', ...
                status, ...
                maxG, ...
                blockNote, ...
                'VariableNames', {'EXP', 'Block', 'N_Trials', 'Trial', 'Status', 'Max_G_FDI', 'Notes'});
            detailTables{end+1} = blockTable;
        end
    end

    % calculating valid trials
    validTrials = acceptedTrials + rejectedTrials;

    %% Create subject-level trial details table
    if isempty(detailTables)
        error('No trial-level QC results available for export.');
    end

    trialDetails = vertcat(detailTables{:});

    %% Calculating subject summary
    if totalTrials > 0
        rejectedPercentage = 100 * rejectedTrials / totalTrials;
    else
        rejectedPercentage = NaN;
    end

    % Exclude subject if 30% or more of all trials are rejected
    if rejectedPercentage >= 30
        excluded = "Yes";
    else
        excluded = "No";
    end

    if isempty(subjectNotes)
        subjectNotesText = "";
    else
        subjectNotesText = string(strjoin(subjectNotes, '; '));
    end

    subjectSummary = table( ...
        string(subjectName), ...
        totalTrials, ...
        validTrials, ...
        invalidTrials, ...
        rejectedTrials, ...
        acceptedTrials, ...
        rejectedPercentage, ...
        subjectNotesText, ...
        excluded, ...
        'VariableNames', {'Subject', 'Total_trials', 'Valid_trials', 'Invalid_trials', 'Rejected_trials', 'Accepted_trials', 'Rejected_percentage', 'Notes', 'Excluded'});

    %% Update all subjects' table
    generalFile = fullfile(tablesFolder, 'EMG_QC_AllSubjects.xlsx');

    if isfile(generalFile)
        generalTable = readtable(generalFile, 'TextType', 'string');
        % an all-empty notes column is read as numbers: convert it back to text
        if ~ismember('Notes', generalTable.Properties.VariableNames) || ~isstring(generalTable.Notes)
            generalTable.Notes = repmat("", height(generalTable), 1);
        end
        generalTable.Notes(ismissing(generalTable.Notes)) = "";
        % removing previous entry for this subject
        generalTable(generalTable.Subject == string(subjectName), :) = [];
        % adding updated subject results
        generalTable = [generalTable; subjectSummary];
    else
        generalTable = subjectSummary;
    end

    % Sort subjects alphabetically
    generalTable = sortrows(generalTable, 'Subject');
    writetable(generalTable, generalFile, 'WriteMode', 'overwritesheet');

    %% Export individual subject table
    subjectFile = fullfile(tablesFolder, [char(subjectName), '.xlsx']);

    writetable(trialDetails, subjectFile, 'Sheet', 'Trial Details', 'WriteMode', 'overwritesheet');

    fprintf('\nQC results successfully exported.\n');
    fprintf('General table: %s\n', generalFile);
    fprintf('Subject table: %s\n', subjectFile);
    fprintf('\nSubject: %s\n', subjectName);
    fprintf('Total trials: %d\n', totalTrials);
    fprintf('Rejected trials: %d\n', rejectedTrials);
    fprintf('Rejected percentage: %.2f%%\n', rejectedPercentage);
    fprintf('Excluded: %s\n', excluded);
else
    warning(['Excel export skipped because one or more EXP files ', 'were not processed successfully.']);
end

