%% Safety setup
try
    PsychPortAudio('Close');
catch
end

sca;
clear;
commandwindow;

%% Psychtoolbox setup
AssertOpenGL;
Screen('Preference', 'SkipSyncTests', 0);

%% Experiment configuration

experiment = 3;             % Experiment 1, 2, or 3
taskMode = 'main';           % See ta_auditory_params_all3.m for available modes
subjectID = 'S0002';
run = 1;
deviceName = 'Scarlett';     % Audio device name; '' for system default

p = ta_auditory_params(experiment, taskMode, deviceName);

% Validate visual cue and fixation-dimming settings.
p.ringOrNum = lower(char(p.ringOrNum));
p.grayWhen = lower(char(p.grayWhen));

assert(ismember(p.ringOrNum, {'ring','number'}), ...
    'Invalid cue-display setting.');

assert(ismember(p.grayWhen, {'none','delay','response'}), ...
    'Invalid fixation-dimming setting.');

%% Data organization and filenames

% Generate one timestamp for both the MAT and EDF files
sessionTime = now;

dataRoot = sprintf('data_e%d', p.experiment);
dataDir = fullfile(dataRoot, subjectID);
expName = 'ta-auditory';

% Determine experiment folder and one-letter EDF code
if p.staircasing == 0
    expType = 'main';
    expCode = 'M';
elseif p.staircasing == 1
    expType = 'staircasing';
    expCode = 'S';
elseif p.staircasing == 8
    expType = 'psychometric';
    expCode = 'Y';
else
    expType = 'practice';
    expCode = 'P';
end

% Create the subject's four experiment folders if they do not exist
dataFolders = {'main', 'staircasing', 'psychometric', 'practice'};

for iDataFolder = 1:numel(dataFolders)
    thisDataFolder = fullfile(dataDir, dataFolders{iDataFolder});

    if ~exist(thisDataFolder, 'dir')
        mkdir(thisDataFolder);
    end
end

% Folder for this particular session
sessionDataDir = fullfile(dataDir, expType);

% Send the EDF into the same folder as the MAT file
p.eyeDataDir = sessionDataDir;

% MAT filename:
% SXXXX_type_run0X_ta-auditory_YYYYMMDD_HHMMSS.mat
dataFile = fullfile(sessionDataDir, sprintf( ...
    '%s_%s_run%02d_%s_%s.mat', ...
    subjectID, expType, run, expName, ...
    datestr(sessionTime, 'yyyymmdd_HHMMSS')));

existingRunFiles = dir(fullfile(sessionDataDir, sprintf( ...
    '%s_%s_run%02d_%s_*.mat', ...
    subjectID, expType, run, expName)));

if ~isempty(existingRunFiles)
    error(['Data already exist for subject %s, type %s, ' ...
        'run %02d. Increase the run number or resolve the ' ...
        'existing file first.'], ...
        subjectID, expType, run)
end

% The chosen EDF convention requires a one-digit run number
if p.eyetracking && ...
        (run < 1 || run > 9 || run ~= fix(run))
    error('EyeLink EDF filename requires an integer run number from 1 to 9.')
end

% EDF filename:
% run + experiment code + DDHHMM
% Example: 2M271430.edf
eyeFile = sprintf('%d%s%s', ...
    run, expCode, datestr(sessionTime, 'ddHHMM'));

eyeDataFile = fullfile(sessionDataDir, [eyeFile '.edf']);

% Never overwrite existing MAT or EDF data
if exist(dataFile, 'file')
    error('MAT data file already exists: %s', dataFile)
end

if p.eyetracking && exist(eyeDataFile, 'file')
    error('EDF data file already exists: %s', eyeDataFile)
end

%% Initialize experiment output
expt = struct;

if p.staircasing == 1
    % Initialize two interleaved staircases at opposite difficulty levels.
    stairIdx_s1 = numel(p.stairs); % Easiest
    stairIdx_s2 = 1;             % Most difficult

    % Recent responses for updateStaircase.m.
    lastFewAcc_s1 = [];
    lastFewAcc_s2 = [];

    % Store presented sweep slopes and completed trial counts.
    tiltVals_s1 = [];
    tiltVals_s2 = [];

    completedStairTrials_s1 = 0;
    completedStairTrials_s2 = 0;
end

%% Window setup
% Pick the screen on which to display the window
screenNumber = max(Screen('Screens'));
% Open a PTB window
[window, rect] = Screen('OpenWindow', screenNumber); % defaults to full screen
% Get x and y coordinates for the center of the window
[cx, cy] = RectCenter(rect);

%% Sound setup -- must occur before EyeLink initialization/calibration

% Close any previously open audio devices
PsychPortAudio('Close');

% Initialize low-latency PsychPortAudio
InitializePsychSound(1);

% Open the experiment's stereo output device
reqlatencyclass = 1;

pahandle = PsychPortAudio('Open', p.deviceNum, [], reqlatencyclass, p.Fs, 2);

%% EyeLink setup
if p.eyetracking
    % eyeFile and p.eyeDataDir were created above using sessionTime
    [el, exitFlag] = rd_eyeLink('eyestart', window, eyeFile);
    if exitFlag
        return
    end

    [~, exitFlag] = rd_eyeLink('calibrate', window, el);
    if exitFlag
        return
    end
else
    eyeFile = '';
end

%% Window properties
% Get the color code for white
white = WhiteIndex(window);  

% Get window size
[screenWidthPx, screenHeightPx] = Screen('WindowSize', window);

% Get refresh rate
flipInterval = Screen('GetFlipInterval', window); % frame duration (s)

% Request the screen to flip half a refresh (the "slack" time) before we 
% actually want the screen to change. This helps to avoid late screen
% flips. So let's define this "slack" variable for convenience.
slack = flipInterval/2;

%% Keyboard
% Check all "devices" (keyboards, mice) for response input
devNum = -1;

%% Calculate stimulus dimensions (px) and position
% Detect physical screen width if not manually specified.
if isempty(p.screenWidthCm)
    p.screenWidthCm = Screen('DisplaySize', screenNumber)/10;
end
pixelsPerDegree = ang2pix(1, p.screenWidthCm, screenWidthPx, p.viewDistCm);

fixSize = p.fixSize*pixelsPerDegree;
outerRingSize = p.outerRingSize*pixelsPerDegree;
innerRingSize = p.innerRingSize*pixelsPerDegree;
eyetrackSize = (p.eyetrackSize/2) * pixelsPerDegree;
fixBreakTextOffsetPx = p.fixBreakTextOffset * pixelsPerDegree;

%% Main experiment trial generation

if p.staircasing == 0
    % Define experimental conditions.
    responseCues = p.responseCues;
    cueValidities = p.mainCueValidities;
    targetAxes = p.targetAxes;
    sweepDirs = p.sweepDirs;

    % find the most recently saved staircase session
    staircaseDir = fullfile(dataDir, 'staircasing');
    
    staircaseFiles = dir(fullfile(staircaseDir, sprintf( ...
        '%s_staircasing_run*_ta-auditory_*.mat', subjectID)));
    
    if isempty(staircaseFiles)
        error('No staircase data file found for subject %s.', subjectID)
    end
    
    [~, newestStaircaseIdx] = max([staircaseFiles.datenum]);
    
    thresholdFile = fullfile( ...
        staircaseDir, staircaseFiles(newestStaircaseIdx).name);
    expt_staircase = load(thresholdFile, 'expt');
    subjectThresholdMean = expt_staircase.expt.threshold_avg;
    sweepTilts = targetAxes*subjectThresholdMean;
    
    % conditions / factors - we want them counterbalanced AKA all combinations of all
    % things, with equal amounts of each combination (pseudorandom)
    nResponseCues = numel(responseCues);
    nCueValidities = numel(cueValidities);
    nTargetAxes = numel(targetAxes);
    nSweepDirs = numel(sweepDirs);
    
    %generate all factorial condition combinations
    trials = fullfact([nResponseCues nCueValidities nTargetAxes nTargetAxes nSweepDirs nSweepDirs]);
    trials = repmat(trials, p.mainConditionRepeats, 1);
    nTrials = p.experimentTrials;

    % Generate and save the complete trial order on the first run.
    trialOrderFile = fullfile(dataDir, 'main', ...
        sprintf('%s_trialOrder.mat', subjectID));

    if run == 1
        trialOrder = [];

        for iSession = 1:p.mainSessionPermutations
            trialOrder = [trialOrder, randperm(size(trials,1))];
        end

        existingTrialOrderFile = dir(trialOrderFile);
        if ~isempty(existingTrialOrderFile) && ...
                ~strcmp(subjectID, 'test') && ~strcmp(subjectID, 'testy')
            error('Trial order file already exists!')
        else
            save(trialOrderFile, "trialOrder")
        end
    end

    % Load the saved trial order and select trials for the current run.
    load(trialOrderFile, 'trialOrder');
    trialNumberBegins = (run-1)*nTrials + 1;
    trialNumberEnds = run*nTrials;
    trialOrder = trialOrder(trialNumberBegins:trialNumberEnds);
end

%% Staircasing
if p.staircasing == 1
    % Define staircase conditions (neutral precues only).
    responseCues = p.responseCues;
    cueValidities = 0;
    targetAxes = p.targetAxes;
    sweepDirs = p.sweepDirs;
    sweepTilts = targetAxes*p.staircaseInitialSlope;
    
    % conditions / factors - we want them counterbalanced AKA all combinations of all
    % things, with equal amounts of each combination (pseudorandom)
    nResponseCues = numel(responseCues);
    nCueValidities = numel(cueValidities);
    nTargetAxes = numel(targetAxes);
    nSweepDirs = numel(sweepDirs);
    
    % generate all condition combinations
    trials_stair = fullfact([nResponseCues nCueValidities ...
        nTargetAxes nTargetAxes nSweepDirs nSweepDirs]);
    
    nTrials_stair = p.staircaseTrials;
    trials_stair = repmat(trials_stair, ...
        ceil(nTrials_stair/size(trials_stair,1)), 1);
    
    % generate random trial order
    trialOrder_stair = randperm(size(trials_stair,1));
    trialOrder_stair = trialOrder_stair(1:nTrials_stair);
    currentStaircase = 1;
    
    nTrials = nTrials_stair;
    trialOrder = trialOrder_stair;
    trials = trials_stair;
end

%% Single-target demonstration
if p.staircasing == 2
    % Present individual sweeps at two difficulty levels.
    responseCues = 1;
    cueValidities = [0 0]; % Neutral cues, two repetitions
    targetAxes = p.targetAxes;
    sweepDirs = p.sweepDirs;
    sweepTilts = p.demoSlopes;

    nResponseCues = numel(responseCues);
    nCueValidities = numel(cueValidities);
    nTargetAxes = numel(targetAxes);
    nSweepDirs = numel(sweepDirs);
    % count the sweepTilts in the trial sequence
    nSweepTilts = numel(sweepTilts);
    
    trials = fullfact([nResponseCues nCueValidities nTargetAxes nSweepDirs nSweepTilts]);
    sweepTiltsPractice = vertcat(sweepTilts(1)*targetAxes, sweepTilts(2)*targetAxes);

    nTrials = size(trials,1);

    % Randomize easier trials first, followed by harder trials.
    halfTrials = nTrials/2;
    trialOrder = [randperm(halfTrials), ...
                  randperm(halfTrials) + halfTrials];
end

%% Neutral practice (slow or full-speed)
if p.staircasing == 3 || p.staircasing == 4
    % Present easy sweeps with neutral precues.
    responseCues = p.responseCues;
    cueValidities = 0;
    targetAxes = p.targetAxes;
    sweepDirs = p.sweepDirs;
    sweepTilts = targetAxes*p.practiceEasySlope;

    nResponseCues = numel(responseCues);
    nCueValidities = numel(cueValidities);
    nTargetAxes = numel(targetAxes);
    nSweepDirs = numel(sweepDirs);

    trials = fullfact([nResponseCues nCueValidities ...
        nTargetAxes nTargetAxes nSweepDirs nSweepDirs]);

    nTrials = p.practiceTrials;

    trials = repmat(trials, ceil(nTrials/size(trials,1)), 1);

    trialOrder = randperm(size(trials,1));
    trialOrder = trialOrder(1:nTrials);
end

%% Practice with staircased threshold
if p.staircasing == 6 || p.staircasing == 7
    responseCues = p.responseCues;
    targetAxes = p.targetAxes;
    sweepDirs = p.sweepDirs;

    if p.staircasing == 6
        cueValidities = 1; % All valid
    else
        cueValidities = p.mainCueValidities;
    end
    
    % Find the most recently saved staircase session
    staircaseDir = fullfile(dataDir, 'staircasing');
    
    staircaseFiles = dir(fullfile(staircaseDir, sprintf( ...
        '%s_staircasing_run*_ta-auditory_*.mat', subjectID)));
    
    if isempty(staircaseFiles)
        error('No staircase data file found for subject %s.', subjectID)
    end
    
    [~, newestStaircaseIdx] = max([staircaseFiles.datenum]);
    
    thresholdFile = fullfile( ...
        staircaseDir, staircaseFiles(newestStaircaseIdx).name);
    expt_staircase = load(thresholdFile, 'expt');
    subjectThresholdMean = expt_staircase.expt.threshold_avg;
    sweepTilts = targetAxes*subjectThresholdMean;
    
    % conditions / factors - we want them counterbalanced AKA all combinations of all
    % things, with equal amounts of each combination (pseudorandom)
    nResponseCues = numel(responseCues);
    nCueValidities = numel(cueValidities);
    nTargetAxes = numel(targetAxes);
    nSweepDirs = numel(sweepDirs);

    trials = fullfact([nResponseCues nCueValidities ...
        nTargetAxes nTargetAxes nSweepDirs nSweepDirs]);

    nTrials = p.practiceTrials;

    trials = repmat(trials, ceil(nTrials/size(trials,1)), 1);

    trialOrder = randperm(size(trials,1));
    trialOrder = trialOrder(1:nTrials);
end

%% Psychometric function self pilot j.w.
if p.staircasing == 8
    % Single-target trials at a fixed sweep slope.
    responseCues = 1;
    cueValidities = [0 0 0]; % Neutral cues, three repetitions
    targetAxes = p.psychometricAxes;
    sweepDirs = p.sweepDirs;
    sweepTilts = targetAxes*p.psychometricSlope;
    
    % conditions / factors - we want them counterbalanced AKA all combinations of all
    % things, with equal amounts of each combination (pseudorandom)
    nResponseCues = numel(responseCues);
    nCueValidities = numel(cueValidities);
    nTargetAxes = numel(targetAxes);
    nSweepDirs = numel(sweepDirs);
    
    trials = fullfact([nResponseCues nCueValidities nTargetAxes nSweepDirs]);
    trials = repmat(trials, 5, 1);
    nTrials = size(trials,1);

    %trial Order
    trialOrder = randperm(size(trials,1));
end

%% Validate and preserve the original presentation schedule
if numel(trialOrder) ~= nTrials
     error(['trialOrder contains %d entries, but nTrials is %d. ' ...
        'These must match before the trial loop begins.'], ...
        numel(trialOrder), nTrials);
end

if mod(nTrials, 2) ~= 0
    error('nTrials must be even for the halfway-break logic.')
end

plannedTrialOrder = trialOrder;
   
%% Generate trials data (from rd_cupcakeAperture)
%Construct trials matrix
trials_headers = {'responseCue','cueValidity','targetAxisT1',...
    'targetAxisT2','sweepDirT1','sweepDirT2','attendCue','responseKey',...
    'responseDir','confidenceLevel','correct','rt','sweepTilt',...
    'currentStaircase','stairIdx','rtResponseCue','rtResponseAllowed',...
    'abortedTrial','originalTrial'};

abortedTrialIdx = strcmp(trials_headers,'abortedTrial');
originalTrialIdx = strcmp(trials_headers,'originalTrial');

% make sure column indices match trials headers
responseCueIdx = strcmp(trials_headers,'responseCue');
cueValidityIdx = strcmp(trials_headers,'cueValidity');
targetAxisT1Idx = strcmp(trials_headers,'targetAxisT1');
targetAxisT2Idx = strcmp(trials_headers,'targetAxisT2');
sweepDirT1Idx = strcmp(trials_headers,'sweepDirT1');
sweepDirT2Idx = strcmp(trials_headers,'sweepDirT2');
attendCueIdx = strcmp(trials_headers,'attendCue');
responseKeyIdx = strcmp(trials_headers,'responseKey');
responseDirIdx = strcmp(trials_headers,'responseDir');
% confidenceLevel:
% 1 = high confidence (Experiment 3)
% 0 = low confidence (Experiment 3)
% NaN = confidence not collected or no valid response
confidenceLevelIdx = strcmp(trials_headers,'confidenceLevel');
correctIdx = strcmp(trials_headers,'correct');
rtIdx = strcmp(trials_headers,'rt');
sweepTiltIdx = strcmp(trials_headers,'sweepTilt');
currentStaircaseIdx = strcmp(trials_headers, 'currentStaircase');
stairIdxIdx = strcmp(trials_headers, 'stairIdx');
rtResponseCueIdx = strcmp(trials_headers,'rtResponseCue');
rtResponseAllowedIdx = strcmp( ...
    trials_headers, 'rtResponseAllowed');

% Each value identifies the source row in trials
originalTrialOrder = trialOrder(:);

% Canonical trial format matching trials_headers
trialTemplate = NaN(size(trials,1), numel(trials_headers));

trialTemplate(:,responseCueIdx)  = trials(:,1);
trialTemplate(:,cueValidityIdx)  = trials(:,2);
trialTemplate(:,targetAxisT1Idx) = trials(:,3);

if p.staircasing == 2
    % One-target practice:
    % column 4 = sweep direction, column 5 = tilt level
    trialTemplate(:,sweepDirT1Idx) = trials(:,4);
    trialTemplate(:,sweepTiltIdx) = sweepTilts(trials(:,5));

elseif p.staircasing == 8
    % One-target psychometric:
    % column 4 = sweep direction
    trialTemplate(:,sweepDirT1Idx) = trials(:,4);
    trialTemplate(:,sweepTiltIdx) = p.psychometricSlope;

else
    % Standard two-target trial format
    trialTemplate(:,targetAxisT2Idx) = trials(:,4);
    trialTemplate(:,sweepDirT1Idx)   = trials(:,5);
    trialTemplate(:,sweepDirT2Idx)   = trials(:,6);
end

trialTemplate(:,abortedTrialIdx) = 0;
trialTemplate(:,originalTrialIdx) = (1:size(trials,1))';

trialResults = trialTemplate(trialOrder,:);


%% Determine mode-specific instructions
if p.staircasing == 0
    instructions = 'This is the main experiment.';

elseif p.staircasing == 1
    instructions = 'This is the staircasing session.';

elseif p.staircasing == 2
    instructions = ['This is a practice session.\n\n' ...
        'You will practice identifying the direction of individual tones.'];

elseif p.staircasing == 3
    instructions = ['This is a practice session.\n\n' ...
        'The events are slowed down to gradually introduce you to the procedure!'];

elseif p.staircasing == 4
    instructions = ['This is a practice session.\n\n' ...
        'The events occur in real-time to introduce you to the timing of the procedure!'];

elseif p.staircasing == 6
    instructions = ['This is a practice session.\n\n' ...
        'The cue before the tones will always indicate which tone you will report.'];

elseif p.staircasing == 7
    instructions = ['This is a practice session.\n\n' ...
        'The cue before the tones might not always match the requested response.'];

elseif p.staircasing == 8
    instructions = 'This is the psychometric function session.';
end

%% Show instruction screen and wait for a button press
Screen('FillRect', window, white*p.backgroundColor);

%% Cue-specific instructions
if p.staircasing == 2 || p.staircasing == 8
    cueInstructions = 'Report the direction of the tone you hear.';

elseif strcmp(p.ringOrNum, 'ring')
    cueInstructions = [ ...
        'Before the tones:\n' ...
        'The inner ring means pay attention to the first tone.\n' ...
        'The outer ring means pay attention to the second tone.\n' ...
        'Both rings mean pay attention to both tones.\n\n' ...
        'After the tones:\n' ...
        'The inner ring means report the first tone.\n' ...
        'The outer ring means report the second tone.'];

elseif strcmp(p.ringOrNum, 'number')
    cueInstructions = [ ...
        'Before the tones:\n' ...
        '1 means pay attention to the first tone.\n' ...
        '2 means pay attention to the second tone.\n' ...
        '12 means pay attention to both tones.\n\n' ...
        'After the tones:\n' ...
        '1 means report the first tone.\n' ...
        '2 means report the second tone.'];
end

%% Response-specific instructions
if p.collectConfidence
    responseInstructions = [ ...
        'Use 1 or 2 if the tone swept up.\n' ...
        'Use 9 or 0 if the tone swept down.\n\n' ...
        '1 or 0 = high confidence.\n' ...
        '2 or 9 = low confidence.'];
else
    responseInstructions = [ ...
        'Press 1 if the tone swept up.\n' ...
        'Press 2 if the tone swept down.'];
end

%% Response-timing instructions
if strcmp(p.grayWhen, 'response')
    timingInstructions = ...
        'Wait until the central fixation dot turns gray before responding.';
else
    timingInstructions = ...
        'Respond after the response cue.';
end

%% Combine instructions
if p.staircasing == 2 || p.staircasing == 8
    taskInstructions = ['There will be one tone. Your goal is to report ' ...
        'whether the tone swept up or swept down.'];
else
    taskInstructions = ['There will be two tones. Your goal is to report ' ...
        'whether the requested tone swept up or swept down.'];
end

instructionsFull = sprintf([ ...
    '%s\n\n' ...
    '%s\n\n' ...
    '%s\n\n' ...
    '%s\n\n' ...
    '%s\n\n' ...
    'You will always receive feedback after each trial.\n\n' ...
    'Feel free to ask any questions now, or press any key ' ...
    'to continue to the task!'], ...
    sprintf(instructions), ...
    taskInstructions, ...
    sprintf(cueInstructions), ...
    sprintf(responseInstructions), ...
    timingInstructions);

DrawFormattedText(window, instructionsFull, 'center', 'center', [1 1 1]*white);
Screen('Flip', window); %command to change what's on the screen. we're drawing on a behind (hidden) window, and at the moment we screenflip, we flip that window to the front position
KbWait(devNum);  
timeStart = GetSecs;

%% Fixation and visual cue setup

if strcmp(p.ringOrNum, 'ring')
    graydark = [0.4, 0.4, 0.4]*white;

elseif strcmp(p.ringOrNum, 'number')
    graydark = [0.5, 0.5, 0.5]*white;
end

graylight = [1, 1, 1]*white;
grayDelay = [0.4, 0.4, 0.4]*white;

colorFixation = [graydark; graydark; graylight];

% Dim-center version of the ordinary fixation.
colorDimFixation = colorFixation;
colorDimFixation(3,:) = grayDelay;

% Fixation geometry.
sizeFixation = [outerRingSize; innerRingSize; fixSize];
sizeLength = sizeFixation(3)/3;

%% Number cue sizing
% Number displayed inside fixation cues
% Scale "2" and "12" so their estimated illuminated areas match "1"
if strcmp(p.ringOrNum, 'number')

    % Scale "2" and "12" to approximately match the
    % illuminated area of "1".
    baseNumberTextSize = round(fixSize * 0.70);

    numberPixelCounts = [43, 57, 100];
    numberSizeScale = sqrt(numberPixelCounts(1) ./ numberPixelCounts);

    % Index 1 = "1", index 2 = "2", index 3 = "12".
    numberTextSizes = round(baseNumberTextSize .* numberSizeScale);

end

%% Generate nonvariable auditory stimulus samples

% Sweep time vector and onset/offset ramp duration.
t = 0:1/p.Fs:p.sweepDur - 1/p.Fs;
rampDurSamples = length(0:1/p.Fs:p.rampDur - 1/p.Fs);
% Silent interval between targets.
SOASamples = zeros(2, length(0:1/p.Fs:p.SOADur - 1/p.Fs));

% Silent intervals before and after the targets.
ISISamples = zeros(2, length(0:1/p.Fs:p.ISIDur - 1/p.Fs));
ISIOffsetSamples = zeros(2, length(0:1/p.Fs:p.ISIOffsetDur - 1/p.Fs));

% Random starting phase, shared across sweeps within the run.
phi = unifrnd(0,2*pi);

%% Generate the click noise (from jw_soundClick)
tclick = linspace(0, p.clickDur*p.Fs, p.clickDur*p.Fs)/p.Fs;
xValue = 2*pi*(tclick-p.clickRampDur)*p.clickFreq;
s = sin(xValue)./(xValue);

% Apply onset and offset ramps.
clickRampDurSamples = length(0:1/p.Fs:p.clickRampDur - 1/p.Fs);
s = CosineSquaredRamp(s, clickRampDurSamples);

% Normalize and scale the click amplitude.
s = s-mean(s);
s = s./rms(s);
s = s.*p.tScale;

% Present the click binaurally.
s = repmat(s, [2,1,1]);

% Silent interval following the click.
clickOffsetDur = round((0.200 - p.clickDur)*p.Fs);

%% Trial-loop initialization

nTrialsOriginal = nTrials;
iTrial = 1;
halfBoundary = nTrialsOriginal / 2;
halfwayBreakShown = false;
driftCorrectedByTrial = false(1,nTrials);

% Show "Fixation break!" at the beginning of the presentation
% immediately following an aborted presentation.
showFixationBreakWarning = false;

%% Trial loop
while iTrial <= nTrials
if ~halfwayBreakShown && iTrial == halfBoundary + 1
    praise = jw_highpraise;

    completedTrialsAtBreak = nTrialsOriginal / 2;
    remainingTrialsAtBreak = nTrialsOriginal - completedTrialsAtBreak;

    takeABreak = sprintf([ ...
        '%s You have completed %d trials!\n\n' ...
        'You have %d trials remaining.\n\n' ...
        'Please feel free to take a short break.\n\n' ...
        'Press any key to continue.'], ...
        praise, completedTrialsAtBreak, remainingTrialsAtBreak);

    Screen('FillRect', window, white*p.backgroundColor);
    DrawFormattedText(window, takeABreak, ...
        'center', 'center', [1 1 1]*white);
    Screen('Flip', window);

    KbPressWait;
    halfwayBreakShown = true;
end

%% Select conditions for the current trial
trialIdx = trialOrder(iTrial);

if p.staircasing == 0 || p.staircasing == 6 || p.staircasing == 7
    %pick trial index
    trialIdx = trialOrder(iTrial);

    %% pick values of all conditions on current trial
    responseCue = trials(trialIdx, responseCueIdx); % takes row from indexed ('random') order, column for respective variable 
    cueValidity = trials(trialIdx, cueValidityIdx);
    targetAxisT1 = trials(trialIdx, targetAxisT1Idx);
    targetAxisT2 = trials(trialIdx, targetAxisT2Idx);
    sweepDirT1 = trials(trialIdx, sweepDirT1Idx);
    sweepDirT2 = trials(trialIdx, sweepDirT2Idx);
    
    %% generate which cue for attending (attendCue) based on cueValidity and responseCue
    % uses 1 (attend T1), 2 (attend T2), and 3 (attend both)
    if cueValidity == 4 % if using cueValidities -1 (invalid), then cue (1 or 2) opposite of responseCue
        if responseCue == 1
            attendCue = 2;
        elseif responseCue == 2
            attendCue = 1;
        end
    elseif cueValidity == 5 % if using cueValidities 0 (neutral), then cue both (3) regardless of responseCue
        attendCue = 3;
    else % if using cueValidities 1 (valid), then cue (1 or 2) respective to responseCue
        attendCue = responseCue;
    end
end

if p.staircasing == 1

    if currentStaircase == 1
        stairIdx = stairIdx_s1;
    elseif currentStaircase == 2
        stairIdx = stairIdx_s2;
    end
    sweepTilts = targetAxes*p.stairs(stairIdx);

    %pick trial index
    trialIdx = trialOrder(iTrial);

    % pick values of all conditions on current trial
    responseCue = trials(trialIdx, 1); % takes row from indexed ('random') order, column for respective variable 
    cueValidity = trials(trialIdx, 2);
    targetAxisT1 = trials(trialIdx, 3);
    targetAxisT2 = trials(trialIdx, 4);
    sweepDirT1 = trials(trialIdx, 5);
    sweepDirT2 = trials(trialIdx, 6);

    attendCue = 3; % all neutral for staircasing
end

if p.staircasing == 2 || p.staircasing == 8
    %pick trial index
    trialIdx = trialOrder(iTrial);
    % pick values of all conditions on current trial
    responseCue = trials(trialIdx, 1); % takes row from indexed ('random') order, column for respective variable 
    cueValidity = trials(trialIdx, 2);
    targetAxisT1 = trials(trialIdx, 3);
    sweepDirT1 = trials(trialIdx, 4);
    %% sweepTilts changes for practice!
    if p.staircasing == 2
        sweepTilts = sweepTiltsPractice(trials(trialIdx, 5),:);
    end

    attendCue = 1; % attend T1 for practice
    responseCue = 1; % respond T1 for practice
end

if p.staircasing == 3 || p.staircasing == 4
    trialIdx = trialOrder(iTrial);

    %% pick values of all conditions on current trial
    responseCue = trials(trialIdx, responseCueIdx); % takes row from indexed ('random') order, column for respective variable 
    cueValidity = trials(trialIdx, cueValidityIdx);
    targetAxisT1 = trials(trialIdx, targetAxisT1Idx);
    targetAxisT2 = trials(trialIdx, targetAxisT2Idx);
    sweepDirT1 = trials(trialIdx, sweepDirT1Idx);
    sweepDirT2 = trials(trialIdx, sweepDirT2Idx);

    attendCue = 3; % all neutral for practice
end

%%
%% Record the proportional sweep tilt used on this presentation
% sweepTilts contains absolute Hz deviations for each target axis.
% Dividing by the corresponding axis recovers the proportional tilt.
trialSweepTilt = ...
    sweepTilts(targetAxisT1) / targetAxes(targetAxisT1);
%% Define ring and number versions of the cues

% Set the normal center-fixation color first
if p.graydarkFixation
    colorFixation(3,:) = graydark;
    numberColor = graylight;
else
    numberColor = graydark;
end

% Start ring cues from ordinary fixation so the center dot never changes
colorsCue = colorFixation;
colorsResponse = colorFixation;

%% Attention precue
if attendCue == 1
    % T1: inner ring or number 1
    textCue = '1';
    colorsCue(2,:) = graylight;

elseif attendCue == 2
    % T2: outer ring or number 2
    textCue = '2';
    colorsCue(1,:) = graylight;

elseif attendCue == 3
    % Neutral: both rings or number 12
    textCue = '12';
    colorsCue(1:2,:) = repmat(graylight, 2, 1);

else
    error('Unexpected attendCue value: %d', attendCue)
end

%% Response cue
if responseCue == 1
    % Report T1: inner ring or number 1
    textResponse = '1';
    colorsResponse(2,:) = graylight;

elseif responseCue == 2
    % Report T2: outer ring or number 2
    textResponse = '2';
    colorsResponse(1,:) = graylight;

else
    error('Unexpected responseCue value: %d', responseCue)
end

%% Generate T1 and T2
    % Generate T1 and T2 
if p.staircasing ~= 2 && p.staircasing ~= 8
    Targets = zeros(2,length(t),2);
    for target = 1:2
        if target == 1
           targetAxis = targetAxisT1;
           sweepDir = sweepDirT1;
        elseif target == 2
           targetAxis = targetAxisT2;
           sweepDir = sweepDirT2;
        end
        if sweepDir == 1
            freqStart = targetAxes(targetAxis) - sweepTilts(targetAxis); % start frequency
            freqEnd = targetAxes(targetAxis) + sweepTilts(targetAxis); % end frequency
        elseif sweepDir == 2
        	freqStart = targetAxes(targetAxis) + sweepTilts(targetAxis); % start frequency
            freqEnd = targetAxes(targetAxis) - sweepTilts(targetAxis); % end frequency 
        end
        y = chirp(t,freqStart,p.sweepDur,freqEnd,p.method,phi);
        y = CosineSquaredRamp(y,rampDurSamples);
        y = y-mean(y); % Next three lines are setting the overall level
        y = y./rms(y);
        y = y.*p.tScale;
        if p.earStim
            Targets(randi([1 2]),:,target) = y;
        else
            %Targets(1,:,target) = y;
            Targets(1:2,:,target) = repmat(y,[2,1,1]);
            %Targets(2,:,target) = y;
        end
    end
end

if p.staircasing == 2 || p.staircasing == 8
    Targets = zeros(2,length(t),2);
    for target = 1%:2
        if target == 1
           targetAxis = targetAxisT1;
           sweepDir = sweepDirT1;
        %elseif target == 2
           %targetAxis = targetAxisT2;
           %sweepDir = sweepDirT2;
        end
        if sweepDir == 1
            freqStart = targetAxes(targetAxis) - sweepTilts(targetAxis); % start frequency
            freqEnd = targetAxes(targetAxis) + sweepTilts(targetAxis); % end frequency
        elseif sweepDir == 2
        	freqStart = targetAxes(targetAxis) + sweepTilts(targetAxis); % start frequency
            freqEnd = targetAxes(targetAxis) - sweepTilts(targetAxis); % end frequency 
        end
        y = chirp(t,freqStart,p.sweepDur,freqEnd,p.method,phi);
        y = CosineSquaredRamp(y,rampDurSamples);
        y = y-mean(y); % Next three lines are setting the overall level
        y = y./rms(y);
        y = y.*p.tScale;
        Targets(1,:,target) = y;
        %Targets(2,:,target) = y;
    end
end

%% Assemble auditory stimulus
earDist = p.earDist;

if p.distractor
    ISISamplesDist = jw_addDistractors(ISISamples, earDist);
    SOASamplesDist = jw_addDistractors(SOASamples, earDist);
    ISIOffsetSamplesDist = jw_addDistractors(ISIOffsetSamples, earDist);

    trialStim = horzcat(ISISamplesDist(:,:), ...
        Targets(:,:,1), SOASamplesDist(:,:), ...
        Targets(:,:,2), ISIOffsetSamplesDist(:,:));
else
    trialStim = horzcat(ISISamples(:,:), ...
        Targets(:,:,1), SOASamples(:,:), ...
        Targets(:,:,2), ISIOffsetSamples(:,:));
end

% Add auditory clicks before and after the target sequence.
trialStim = horzcat(s(:,:), zeros(2,clickOffsetDur), ...
    trialStim(:,:), s(:,:), zeros(2,clickOffsetDur));

% Load the complete auditory stimulus into the audio buffer.
PsychPortAudio('FillBuffer', pahandle, trialStim);

%% Draw fixation and wait until EyeLink is ready
jw_drawFixation(window, cx, cy, 3, ...
    sizeFixation, colorFixation, sizeLength);

% If fixation broke on the immediately preceding presentation,
% show the warning while waiting for good fixation
if p.eyetracking && showFixationBreakWarning
    Screen('TextSize', window, p.fixBreakTextSize);

    DrawFormattedText(window, 'Fixation break!', ...
        'center', cy - fixBreakTextOffsetPx, ...
        [1 1 1]*white);
end

timeFix = Screen('Flip', window);

driftCorrected = 0;

if p.eyetracking
    % This returns only after recording is active and good fixation
    % has been held. It reports whether drift correction occurred.
    driftCorrected = rd_eyeLink('trialstart', window, ...
        {el, iTrial, cx, cy, eyetrackSize});
    driftCorrectedByTrial(iTrial) = logical(driftCorrected);
    % Preserve the correspondence between EDF presentations and MAT rows,
    % including trials that were aborted and appended to the end.
    Eyelink('Message', ...
        'TRIAL_META PRESENTATION %d ORIGINAL %d TRIALIDX %d', ...
        iTrial, originalTrialOrder(iTrial), trialIdx);

    % Drift correction/setup may have replaced the display.
    % Restore normal fixation and begin the full pre-cue buffer here.
    jw_drawFixation(window, cx, cy, 3, ...
        sizeFixation, colorFixation, sizeLength);
    timeFix = Screen('Flip', window);

    % Good fixation has now been achieved. The warning was only for
    % the current presentation, so do not show it again automatically.
    showFixationBreakWarning = false;

    Eyelink('Message', 'EVENT_FIXATION_BUFFER_ONSET');

    if driftCorrected
        Eyelink('Message', 'POST_DRIFT_FIXATION_BUFFER');
    end
end

    %% generate the cue itself
%% Draw attention precue into the back buffer
if strcmp(p.ringOrNum, 'ring')
    jw_drawFixation(window, cx, cy, 3, ...
        sizeFixation, colorsCue, sizeLength);

elseif strcmp(p.ringOrNum, 'number')
    jw_drawFixation(window, cx, cy, 3, ...
        sizeFixation, colorFixation, sizeLength);

    % attendCue 1, 2, or 3 corresponds to "1", "2", or "12"
    Screen('TextSize', window, numberTextSizes(attendCue));

    DrawFormattedText(window, textCue, ...
        'center', 'center', numberColor);
end

stopThisTrial = 0;
fixation = 1;

%% Present attention precue and start audio playback

timeCueOnset = Screen('Flip', window, ...
    timeFix + p.preCueFixDur - slack);

if p.eyetracking
    Eyelink('Message', ...
        'EVENT_PRECUE_ONSET FORMAT %s CUE %d', ...
        upper(p.ringOrNum), attendCue);
end

timeTrial = PsychPortAudio('Start', pahandle, [], [], 1);

if p.eyetracking
    % Marks the initial click/audio-buffer onset, not T1 onset.
    Eyelink('Message', 'EVENT_AUDIO_START');
end

%% Attention precue offset
jw_drawFixation(window, cx, cy, 3, ...
    sizeFixation, colorFixation, sizeLength);

if p.eyetracking
    while GetSecs < timeCueOnset + p.precueDur - flipInterval && ~stopThisTrial
        WaitSecs(0.01);
        fixation = rd_eyeLink('fixcheck', window, ...
            {cx, cy, eyetrackSize});

        if ~fixation
            stopThisTrial = 1;
        end
    end
end

timeCueOffset = Screen('Flip', window, ...
    timeCueOnset + p.precueDur - slack);

if p.eyetracking
    Eyelink('Message', 'EVENT_PRECUE_OFFSET');
end

if p.eyetracking
    fixation = rd_eyeLink('fixcheck', window, ...
        {cx, cy, eyetrackSize});

    if ~fixation
        stopThisTrial = 1;
    end
end

%% Target presentation and fixation monitoring
if p.targetBlips
    colorTargetBlips = [graydark; graydark; graydark];

    if p.graydarkFixation
        colorTargetBlips(3,:) = graylight;
    end

    jw_drawFixation(window, cx, cy, 3, ...
        sizeFixation, colorTargetBlips, sizeLength);
    timeT1Onset = Screen('Flip', window, ...
        timeCueOffset + p.ISIDur - slack);

    jw_drawFixation(window, cx, cy, 3, ...
        sizeFixation, colorFixation, sizeLength);
    timeT1Offset = Screen('Flip', window, ...
        timeT1Onset + p.sweepDur - slack);

    jw_drawFixation(window, cx, cy, 3, ...
        sizeFixation, colorTargetBlips, sizeLength);
    timeT2Onset = Screen('Flip', window, ...
        timeT1Offset + p.SOADur - slack);

    jw_drawFixation(window, cx, cy, 3, ...
        sizeFixation, colorFixation, sizeLength);
    timeT2Offset = Screen('Flip', window, ...
        timeT2Onset + p.sweepDur - slack);

    WaitSecs(p.ISIOffsetDur);

elseif p.eyetracking
    % Monitor fixation throughout auditory stimulus presentation.
    tEndFixCheck = GetSecs + p.ISIDur + p.sweepDur + ...
        p.SOADur + p.sweepDur + p.ISIOffsetDur;

    while GetSecs < tEndFixCheck && ~stopThisTrial
        WaitSecs(0.01);
        fixation = rd_eyeLink('fixcheck', window, ...
            {cx, cy, eyetrackSize});

        if ~fixation
            stopThisTrial = 1;
        end
    end

else
    % Preserve original timing when eye tracking is disabled.
    WaitSecs(p.ISIDur + p.sweepDur + p.SOADur + ...
        p.sweepDur + p.ISIOffsetDur);
end

%% collect response

% Final fixation check immediately before response-cue onset
if p.eyetracking && ~stopThisTrial
    fixation = rd_eyeLink('fixcheck', window, {cx, cy, eyetrackSize});
    if ~fixation
        stopThisTrial = 1;
    end
end

% Show the response cue only if fixation has remained valid so far
if ~stopThisTrial

    %% Draw response cue into the back buffer
    if strcmp(p.ringOrNum, 'ring')
        jw_drawFixation(window, cx, cy, 3, ...
            sizeFixation, colorsResponse, sizeLength);

    elseif strcmp(p.ringOrNum, 'number')
        jw_drawFixation(window, cx, cy, 3, ...
            sizeFixation, colorFixation, sizeLength);

        % responseCue is either 1 or 2
        Screen('TextSize', window, numberTextSizes(responseCue));

        DrawFormattedText(window, textResponse, ...
            'center', 'center', numberColor);
    end

    % One flip controls onset for either cue type
    timeResponseOnset = Screen('Flip', window);

    if p.eyetracking
        Eyelink('Message', ...
            'EVENT_RESPONSE_CUE_ONSET FORMAT %s CUE %d', ...
            upper(p.ringOrNum), responseCue);
    end

    % Prepare the fixation shown after the response cue disappears
    if strcmp(p.grayWhen, 'delay')
        colorAfterResponseCue = colorDimFixation;
    else
        colorAfterResponseCue = colorFixation;
    end
    
    jw_drawFixation(window, cx, cy, 3, ...
        sizeFixation, colorAfterResponseCue, sizeLength);

    % Draw fixation alone so the number disappears at cue offset
    %jw_drawFixation(window, cx, cy, 3, ...
      %  sizeFixation, colorFixation, sizeLength);

    % Require fixation throughout the 200-ms response cue
    if p.eyetracking
        while GetSecs < timeResponseOnset + p.responseCueDur - flipInterval && ...
            ~stopThisTrial
            WaitSecs(0.01);

            fixation = rd_eyeLink('fixcheck', window, ...
                {cx, cy, eyetrackSize});

            if ~fixation
                stopThisTrial = 1;
            end
        end
    end

    % Response-cue offset: fixation enforcement ends here
    timeDelayOnset = Screen('Flip', window, ...
        timeResponseOnset + p.responseCueDur - slack);

    if p.eyetracking && ~stopThisTrial
        fixation = rd_eyeLink('fixcheck', window, ...
            {cx, cy, eyetrackSize});

        if ~fixation
            stopThisTrial = 1;
        end
    end

    if p.eyetracking
        Eyelink('Message', 'EVENT_RESPONSE_CUE_OFFSET');
    end
end

% Abort and requeue any trial with a fixation break
if stopThisTrial
    PsychPortAudio('Stop', pahandle);

    % The immediately following presentation should display
    % the fixation-break warning
    showFixationBreakWarning = true;

    if p.eyetracking
        Eyelink('Message', 'TRIAL_ABORT_FIXATION_BREAK');
    end

    % Preserve the presented conditions and mark the attempt as aborted
    trialResults(iTrial,attendCueIdx) = attendCue;
    
    % Store sweep tilt for every experiment mode
    trialResults(iTrial,sweepTiltIdx) = trialSweepTilt;
    
    % Staircase-specific information
    if p.staircasing == 1
        trialResults(iTrial,currentStaircaseIdx) = currentStaircase;
        trialResults(iTrial,stairIdxIdx) = stairIdx;
    end
    
    trialResults(iTrial,abortedTrialIdx) = 1;
    trialResults(iTrial,originalTrialIdx) = originalTrialOrder(iTrial);

    % Construct the retry presentation
    retryTrialOrder = trialOrder(iTrial);
    retryOriginalTrial = originalTrialOrder(iTrial);
    
    retryResult = trialTemplate(retryTrialOrder,:);
    
    if iTrial <= halfBoundary
        % Insert retry at the end of the first half, before half two
        insertIdx = halfBoundary + 1;
    
        trialOrder = [ ...
            trialOrder(1:halfBoundary), ...
            retryTrialOrder, ...
            trialOrder(insertIdx:end)];
    
        originalTrialOrder = [ ...
            originalTrialOrder(1:halfBoundary); ...
            retryOriginalTrial; ...
            originalTrialOrder(insertIdx:end)];
    
        trialResults = [ ...
            trialResults(1:halfBoundary,:); ...
            retryResult; ...
            trialResults(insertIdx:end,:)];
    
        driftCorrectedByTrial = [ ...
            driftCorrectedByTrial(1:halfBoundary), ...
            false, ...
            driftCorrectedByTrial(insertIdx:end)];
    
        halfBoundary = halfBoundary + 1;
    else
        % Second-half retries go to the end of the second half
        trialOrder(end+1) = retryTrialOrder;
        originalTrialOrder(end+1) = retryOriginalTrial;
        trialResults(end+1,:) = retryResult;
        driftCorrectedByTrial(end+1) = false;
    end
    
    nTrials = nTrials + 1;

    jw_drawFixation(window, cx, cy, 3, ...
        sizeFixation, colorFixation, sizeLength);
    Screen('Flip', window);
    WaitSecs(0.500);

    if p.eyetracking
        Eyelink('Message', 'TRIAL_END %d', iTrial);
        rd_eyeLink('stoprecording', window, []);
    end

    iTrial = iTrial + 1;
    continue
end

%% Response availability

% Prepare the fixation shown once responses become allowed.
if strcmp(p.grayWhen, 'response')
    colorResponseAllowed = colorDimFixation;
else
    colorResponseAllowed = colorFixation;
end

% No fixation requirement after response-cue offset.
if p.responseDelayDur > p.responseCueDur

    jw_drawFixation(window, cx, cy, 3, ...
        sizeFixation, colorResponseAllowed, sizeLength);

    timeResponseAllowed = Screen('Flip', window, ...
        timeDelayOnset + p.responseDelayDur - p.responseCueDur - slack);

else
    % Responses are allowed immediately after response-cue offset.
    timeResponseAllowed = timeDelayOnset;
end

if p.eyetracking
    Eyelink('Message', 'EVENT_RESPONSE_ALLOWED');
end

%% Collect keyboard response
if p.collectConfidence

    KbReleaseWait(devNum);

    allowedKeys = p.allowedResponseKeys;

    validResponse = 0;
    while ~validResponse
        [secs, keyCode] = KbWait(devNum);
        responseKey = find(keyCode);

        if numel(responseKey) == 1 && ismember(responseKey, allowedKeys)
            validResponse = 1;
        else
            KbReleaseWait(devNum);
        end
    end

else
    % Preserve original E1/E2 response collection.
    [secs, keyCode] = KbWait(devNum);
    responseKey = find(keyCode);
end

rt = secs - timeTrial;
rtResponseCue = secs - timeResponseOnset;
rtResponseAllowed = secs - timeResponseAllowed;

%% Interpret response direction and confidence

% responseDir:
% 1 = up
% 2 = down
% 3 = invalid response
%
% confidenceLevel:
% 1 = high
% 0 = low
% NaN = confidence not collected

if p.collectConfidence

    % Experiment 3: four-key response mapping.
    if ismember(responseKey, [p.keyOne p.keyTwo])
        responseDir = 1; % Up

    elseif ismember(responseKey, [p.keyNine p.keyZero])
        responseDir = 2; % Down

    else
        error('Unexpected accepted response key: %d', responseKey)
    end

    % Determine confidence level.
    if ismember(responseKey, [p.keyOne p.keyZero])
        confidenceLevel = 1;
        confidenceText = 'HIGH';
    else
        confidenceLevel = 0;
        confidenceText = 'LOW';
    end

else

    % Experiments 1 and 2: two-key response mapping.
    if isequal(responseKey, p.keyOne)
        responseDir = 1; % Up

    elseif isequal(responseKey, p.keyTwo)
        responseDir = 2; % Down

    else
        responseDir = 3; % Invalid response
    end

    confidenceLevel = NaN;
    confidenceText = 'NA';
end

if responseCue == 1
   responseDirCorrect = sweepDirT1;
elseif responseCue == 2
   responseDirCorrect = sweepDirT2;
end

if responseDir == responseDirCorrect
   colorFeedback = [0,1,0]*white;
   correct = 1;
else
   colorFeedback = [1,0,0]*white; 
   correct = 0;
end

if p.eyetracking
    Eyelink('Message', ...
        ['RESPONSE PRESENTATION %d KEY %d DIR %d ' ...
         'CONFIDENCE %s CORRECT %d'], ...
        iTrial, responseKey, responseDir, ...
        confidenceText, correct);
end
colorsFeedback = [graydark; graydark; colorFeedback];

% Store trial info
trialResults(iTrial,attendCueIdx) = attendCue;
% If people press 2 keys, we would still want a record of that
% cell array to save all responseKey
expt.allResponseKeys{iTrial} = responseKey;
%% look upward and make sure this functions well, esp. with correctness / feedback
% note - do not overwrite variables!
if numel(responseKey) > 1
    trialResults(iTrial,responseKeyIdx) = NaN;
else
    trialResults(iTrial,responseKeyIdx) = responseKey;
end
%% Think about making responseKey a cell array
trialResults(iTrial,responseDirIdx) = responseDir;
trialResults(iTrial,correctIdx) = correct;
trialResults(iTrial,rtIdx) = rt;
trialResults(iTrial,confidenceLevelIdx) = ...
    confidenceLevel;
trialResults(iTrial,rtResponseCueIdx) = rtResponseCue;
trialResults(iTrial,rtResponseAllowedIdx) = ...
    rtResponseAllowed;

% Store the proportional sweep tilt for every experiment mode
trialResults(iTrial,sweepTiltIdx) = trialSweepTilt;

% Store staircase-specific information only during staircasing
if p.staircasing == 1
    trialResults(iTrial,currentStaircaseIdx) = currentStaircase;
    trialResults(iTrial,stairIdxIdx) = stairIdx;
end

% If staircasing, updateStaircase and getReversalValues
if p.staircasing == 1 && currentStaircase == 1
    [stairIdx, lastFewAcc_s1] = updateStaircase(p.stairs, stairIdx, lastFewAcc_s1, correct);
    stairIdx_s1 = stairIdx;
    stairValues(iTrial) = stairIdx;
    completedStairTrials_s1 = completedStairTrials_s1 + 1;
    stairValues_s1(completedStairTrials_s1) = stairIdx;
    reversalValues_s1 = getReversalValues(stairValues_s1);
    % Show the current threshold estimate
    if numel(reversalValues_s1)>=5 %9 %5
        % Average the last 5 reversals to get threshold
        threshold_s1 = mean(p.stairs(reversalValues_s1(end-4:end)));
        fprintf('Stair 1 threshold estimate = %f\n', threshold_s1)
    else
        threshold_s1 = [];
    end
    % Swap to the other staircase for the upcoming trial
    currentStaircase=2;
elseif p.staircasing == 1 && currentStaircase == 2
    [stairIdx, lastFewAcc_s2] = updateStaircase(p.stairs, stairIdx, lastFewAcc_s2, correct);
    stairIdx_s2 = stairIdx;
    stairValues(iTrial) = stairIdx;
    completedStairTrials_s2 = completedStairTrials_s2 + 1;
    stairValues_s2(completedStairTrials_s2) = stairIdx;
    reversalValues_s2 = getReversalValues(stairValues_s2);
    % Show the current threshold estimate
    if numel(reversalValues_s2)>=5 %10 %5
        % Average the last 5 reversals to get threshold
        threshold_s2 = mean(p.stairs(reversalValues_s2(end-4:end)));
        fprintf('Stair 2 threshold estimate = %f\n', threshold_s2)
    else
        threshold_s2 = [];
    end
    % Swap to the other staircase for the upcoming trial
    currentStaircase=1;
end

jw_drawFixation(window, cx, cy, 3, sizeFixation, colorsFeedback, sizeLength);
% drawFixation(window, cx, cy, fixSize, colorFeedback);
Screen('Flip', window);
WaitSecs(0.500);

if p.eyetracking
    Eyelink('Message', 'TRIAL_END %d', iTrial);
    rd_eyeLink('stoprecording', window, []);
end

iTrial = iTrial + 1;
end

%% Additional store expt info
%% Session and design metadata
expt.sessionTime = sessionTime;
expt.sessionTimeString = datestr(sessionTime, 'yyyymmdd_HHMMSS');

expt.experiment = p.experiment;
expt.expType = expType;
expt.expName = expName;

expt.trials = trials;
expt.targetAxes = targetAxes;
expt.sweepDirs = sweepDirs;
expt.responseCues = responseCues;
expt.cueValidities = cueValidities;

% sweepTilt is stored as a proportion of the target-axis frequency
expt.sweepTiltDefinition = ...
    'Proportional frequency deviation from the target axis';

% Planned order versus actual presentation order after retries
expt.plannedTrialOrder = plannedTrialOrder;
expt.finalPresentationOrder = trialOrder;

expt.nTrialsOriginal = nTrialsOriginal;
expt.nPresentations = nTrials;

expt.dataFile = dataFile;

if p.eyetracking
    expt.eyeDataFile = eyeDataFile;
end

%% Store expt info
expt.subjectID = subjectID;
expt.run = run;
expt.p = p;
expt.whenSaved = datestr(now);
expt.trials_headers = trials_headers;
expt.trialResults = trialResults;
if p.staircasing == 1
    expt.threshold_s1 = threshold_s1;
    expt.threshold_s2 = threshold_s2;
    threshold_avg = mean([threshold_s1, threshold_s2]);
    expt.threshold_avg = threshold_avg;
    expt.stairs = p.stairs;
end
%% Print accuracy
completedTrials = trialResults(:,abortedTrialIdx)==0 & ...
    ~isnan(trialResults(:,correctIdx));

correctProportion = mean(trialResults(completedTrials,correctIdx));
correctPercent = correctProportion*100;

expt.correctProportion = correctProportion;
expt.correctPercent = correctPercent;

% Save what kind of run this was
expt.whichExperiment = p.staircasing;

expt.originalTrialOrder = originalTrialOrder;
expt.driftCorrectedByTrial = driftCorrectedByTrial;

if p.eyetracking
    expt.eyeFile = eyeFile;
    expt.eyeDataDir = p.eyeDataDir;
end

%% Analyze and save data

saveData = 1;

if saveData
    save(dataFile, 'expt');
end

% Transfer the EDF after the behavioral data are safely saved
if p.eyetracking
    rd_eyeLink('eyestop', window, {eyeFile, p.eyeDataDir});

    expt.eyeDataTransferred = ...
        exist(eyeDataFile, 'file') == 2;

    if ~expt.eyeDataTransferred
        warning('EDF transfer could not be verified: %s', ...
            eyeDataFile);
    end

    % Update the MAT file with the transfer result
    save(dataFile, 'expt');
end

%% Add a feedback screen! Detailing accuracy
praise = jw_highpraise;
correctPercentString = num2str(correctPercent);
feedback = sprintf('%s Your task accuracy was %s%s!', praise, correctPercentString, '%');
Screen('FillRect', window, white*p.backgroundColor);
DrawFormattedText(window, feedback, 'center', 'center', [1 1 1]*white);
Screen('Flip', window); %command to change what's on the screen. we're drawing on a behind (hidden) window, and at the moment we screenflip, we flip that window to the front position


%% Close the program safely
WaitSecs(2);

% Wait for a press and then wait until the key is fully released.
% This prevents held keys from spilling into the MATLAB command window.
KbPressWait(devNum);
KbReleaseWait(devNum);

%% Shut down shared audio safely

% Mute first to reduce the chance of a loud shutdown transient.
try
    PsychPortAudio('Volume', pahandle, 0);
    WaitSecs(0.050);
catch ME
    warning('Could not mute PsychPortAudio before closing: %s', ...
        ME.message);
end

%{
% Snd was connected to the shared PsychPortAudio handle.
% Detach it before closing that handle.
try
    Snd('Close');
catch ME
    warning('Could not close Snd cleanly: %s', ME.message);
end
%}

% Only call Stop if playback is actually still active.
try
    paStatus = PsychPortAudio('GetStatus', pahandle);

    if paStatus.Active
        % Wait for the current playback buffer to finish naturally.
        PsychPortAudio('Stop', pahandle, 1);
    end
catch ME
    warning('Could not stop PsychPortAudio cleanly: %s', ...
        ME.message);
end

% Now it is safe to close the underlying audio handle.
try
    PsychPortAudio('Close', pahandle);
catch ME
    warning('Could not close PsychPortAudio handle: %s', ...
        ME.message);

    % Last-resort closure of all PsychPortAudio handles.
    PsychPortAudio('Close');
end

% Close the visual display last.
sca;