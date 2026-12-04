%% For a detailed check with plots (folder or single recording)
clc; 
clear; 
close all;

ft_defaults;

target = "E:\DataT4TE\BEL_S01\BEL_S01_EEG";

firstBlock = 1;              % number given to the first block found
pauseBetweenFiles = true;    % wait for Enter before the next file

%% Find the file(s)
if isfolder(target)
    files = dir(fullfile(target, '*_EXP*.vhdr'));
elseif isfile(target)
    files = dir(target);
else
    error('Target not found: %s', target);
end

if isempty(files)
    error('No .vhdr files found.');
end

% sorting by the number after _EXP_ 
expNum = zeros(numel(files), 1);
for k = 1:numel(files)
    tok = regexp(files(k).name, '_EXP_?(\d*)\.vhdr$', 'tokens', 'once');
    if ~isempty(tok) && ~isempty(tok{1})
        expNum(k) = str2double(tok{1});
    end
end

[~, order] = sort(expNum);
files = files(order);

%% Run the QC with plots ON
opts = struct('plot', true);
nextBlock = firstBlock;
failed = {};

for k = 1:numel(files)
    vhdrFile = fullfile(files(k).folder, files(k).name);
    fprintf('\n<<<<<< File %d/%d: %s >>>>>>\n', k, numel(files), files(k).name);
    try
        [qcResults, nextBlock] = qcEMG(vhdrFile, '', nextBlock, opts);

        % summary of the file in the Command Window
        if isempty(fieldnames(qcResults))
            disp('No block was analysed in this file.');
        else
            for r = 1:numel(qcResults)
                fprintf('\nBlock %d - trial by trial:\n', qcResults(r).globalBlock);
                trialTable = table((1:qcResults(r).nTMS)', ...
                    qcResults(r).trialStatus, ...
                    qcResults(r).maxG_FDI, ...
                    qcResults(r).nActiveWindows_FDI, ...
                    'VariableNames', {'Trial', 'Status', 'Max_G_FDI', 'Active_windows'});
                disp(trialTable);
            end
        end
    catch ME
        warning('File %s failed: %s', files(k).name, ME.message);
        failed{end+1} = files(k).name;
    end

    % pause to have time to look at the figures, then close them
    if pauseBetweenFiles && k < numel(files)
        input('Press Enter to go to the next file (the figures will be closed)... ', 's');
        close all;
    end
end

if ~isempty(failed)
    fprintf('\nFiles not processed:\n');
    fprintf('  %s\n', failed{:});
end
