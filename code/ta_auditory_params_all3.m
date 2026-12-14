function p = ta_auditory_params(experiment, taskMode, deviceName)
% Parameters for Experiments 1–3 of Wang, Conroy, & Denison (Cognition).
% Example: p = ta_auditory_params(3, 'main', 'Scarlett');
% Edit hardware settings below to match the local experimental setup.

%% Experiment and task mode
validateattributes(experiment, {'numeric'}, {'scalar','integer','>=',1,'<=',3});
if nargin < 2 || isempty(taskMode)
    taskMode = 'main';
end
if nargin < 3
    deviceName = 'Scarlett';
end
p.experiment = experiment;
p.taskMode = lower(char(taskMode));

% Retain numeric mode codes for compatibility with the existing trial loop.
modes = {'main', 'staircase', 'demo', 'practice-neutral-slow', ...
    'practice-neutral-easy', 'practice-valid', 'practice-full', 'psychometric'};
modeCodes = [0 1 2 3 4 6 7 8];
modeIdx = find(strcmp(p.taskMode, modes), 1);
if isempty(modeIdx)
    error('Unknown task mode: %s', p.taskMode);
end
p.staircasing = modeCodes(modeIdx);

%% Hardware and keyboard
% Hardware configuration: adjust to match the local testing setup.
p.screenWidthCm = []; % Automatically detect monitor width if empty.
p.viewDistCm = 57;    % Actual viewing distance in cm.

KbName('UnifyKeyNames');
p.keyOne = KbName('1!');
p.keyTwo = KbName('2@');
p.keyNine = KbName('9(');
p.keyZero = KbName('0)');

% The legacy tasks open a two-channel PsychPortAudio stream.
% Pass '' as deviceName to request the system default device.
p.deviceName = char(deviceName);
if isempty(p.deviceName)
    p.deviceNum = [];
else
    devices = PsychPortAudio('GetDevices');
    matches = find(contains({devices.DeviceName}, p.deviceName) & ...
        [devices.NrOutputChannels] >= 2);
    if isempty(matches)
        error('No stereo output device matches "%s". Check PsychPortAudio(''GetDevices'').', p.deviceName);
    end
    % Preserve first-match selection, but warn when the name is ambiguous.
    if numel(matches) > 1
        warning('Multiple output devices match "%s"; using device %d.', ...
            p.deviceName, devices(matches(1)).DeviceIndex);
    end
    p.deviceNum = devices(matches(1)).DeviceIndex;
end

%% Shared auditory stimulus parameters
p.Fs = 44100;             % Samples per second
p.tLev = 80;              % Arbitrary level setting, not calibrated dB SPL
p.rms1Lev = 100;          % Arbitrary reference level
p.sweepDur = 0.030;       % Seconds
p.rampDur = 0.005;
p.SOA = 0.250;            % Target onset-to-onset interval
p.method = 'logarithmic';
p.ISIDur = 0.800;
p.ISIOffsetDur = 0.470;
p.clickDur = 0.0005;
p.clickFreq = 8000;

%% Shared visual and timing parameters
p.backgroundColor = 0.5;
p.fixColor = 1;

% Fixation and cue geometry (degrees visual angle).
p.outerRingSize = 2.7344;
p.innerRingSize = 1.8230;
p.fixSize = 0.6077;

p.preCueFixDur = 1.000;
p.precueDur = 0.200;
p.responseCueDur = 0.200;

% Legacy image fields, not used in script
p.imPos = [0 0];
p.imDur = 1;
p.gratingSize = 4;
p.gratingSF = 1;
p.gaborSD = 0.5;

%% Experiment-specific design
% Five E1 axes from the original 800–2400 Hz
% E2/E3 use the two-axis sequence within the E1 range
axesE1 = logspace(log10(800), log10(2400), 5);
axesIntermediate = logspace(log10(axesE1(2)), log10(axesE1(4)), 5);
axesE2E3 = logspace(log10(axesIntermediate(2)), log10(axesIntermediate(4)), 2);

p.responseCues = [1 2];
p.mainCueValidities = [1 1 1 -1 0]; % 60% valid, 20% invalid, 20% neutral
p.sweepDirs = {'up','down'};

% Default experimental design (Experiments 1 and 2).
p.targetAxes = axesE2E3;
p.ringOrNum = 'ring';
p.targetBlips = 0; % No visual target blips in these Experiments 1–3.
p.graydarkFixation = 0;
p.grayWhen = 'none';
p.collectConfidence = false;
p.allowedResponseKeys = [p.keyOne p.keyTwo];
% Total interval from response-cue onset to response collection.
% E1/E2 collect responses after the 200-ms cue, without an extra delay.
p.responseDelayDur = p.responseCueDur;
p.eyetracking = 0;
p.eyeDataDir = 'eyedata';
p.eyetrackSize = 3; % Fixation diameter (degrees); E3 converts to pixel radius
p.fixBreakTextSize = 28;
p.fixBreakTextOffset = 1.5;

% Main-task schedule: E2/E3 have 160 trials per run, six runs.
p.experimentTrials = 160;
p.mainRuns = 6;
p.mainConditionRepeats = 3;
p.mainSessionPermutations = 2;

switch experiment
    case 1
        p.targetAxes = axesE1;
        p.experimentTrials = 200;
        p.mainRuns = 5;
        p.mainConditionRepeats = 1;
        p.mainSessionPermutations = 1;

    case 2
        % Use default experimental design.

    case 3
        p.ringOrNum = 'number';
        p.grayWhen = 'response';
        p.collectConfidence = true;
        p.allowedResponseKeys = [p.keyOne p.keyTwo p.keyNine p.keyZero];
        p.responseDelayDur = 0.600;
        p.eyetracking = 1;
end

%% Staircasing and practice
p.stairs = [0.005 0.0075 0.010 0.0225 0.035 0.0475 0.060 ...
    0.085 0.110 0.135 0.160 0.185 0.210 0.235 0.260];
p.staircaseTrials = 160;
p.practiceTrials = 32;
p.demoSlopes = [0.330 0.230];
p.practiceEasySlope = 0.350;
p.staircaseInitialSlope = 0.016; % Legacy initial nominal value; adaptive loop uses p.stairs
p.practiceSlowGap = 1.000;       % Offset-to-onset gap, not onset-to-onset SOA
p.psychometricSlope = 0.016;
p.psychometricAxes = axesE1;     % Legacy mode 8 uses five axes in both runners

% Preserve legacy timing for slow neutral practice.
if p.staircasing == 3
    p.SOA = p.sweepDur + p.practiceSlowGap;
end

%% Legacy task variations (disabled)
p.earStim = 0;
p.distractor = 0;
p.earDist = 0;

%% Derived parameters and validation
p.tScale = 10.^((p.tLev - p.rms1Lev) / 20);
p.SOADur = p.SOA - p.sweepDur;
p.clickRampDur = p.clickDur / 2;

assert(p.SOADur >= 0, 'SOA must be at least the sweep duration.');
assert(p.responseDelayDur >= p.responseCueDur, 'Response interval is shorter than the cue.');
assert(all(diff(p.stairs) > 0), 'Staircase slopes must be strictly increasing.');
assert(mod(p.staircaseTrials,2) == 0, 'Two interleaved staircases require an even trial count.');

% Validate the planned main-task schedule before generating trial orders.
p.mainTotalTrials = numel(p.responseCues) * numel(p.mainCueValidities) * ...
    numel(p.targetAxes)^2 * numel(p.sweepDirs)^2 * ...
    p.mainConditionRepeats * p.mainSessionPermutations;
assert(p.mainTotalTrials == p.experimentTrials * p.mainRuns, ...
    'Main factorial trial count does not match the planned run schedule.');
end
