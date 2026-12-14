function jw_drawFixation(window, cx, cy, rings, size, color, strokeWidth, strokeColor)

% function drawFixation(window, cx, cy, size, color, [strokeWidth==1], [strokeColor==0])
%
% size is a 1- or 2-element vector, [inner outer] diameter. if 1-element,
% will only draw inner fixation dot
%
% stroke is the width of the outline, which lies inside the dot diameters
%
% color is in RGB or grayscale 0-255, [inner; outer]

if nargin < 8
    strokeColor = 0;
end
if nargin < 7
    strokeWidth = 1;
end

% 7-12-2022 TODO
% To give more control over spacing / location, let's try to make this code
% two parts:
% Part 1: Draw the central fixation circle (fillOval, frameOval)
% Part 2: Drawing only rings, NOT filled ovals (exclude FillOval, using
% only FrameOval will create the empty circle)
% ^ This would make it better and more clear that we controlled the Width
% (Could also make two functions)
% E.g. fixation circle, with an optional outline
% E.g. another function that adds additional rings with Strokewidth and
% Color


%{
for iRings = 1:rings
    rect(iRings,:) = [0 0 size(iRings) size(iRings)];
    Screen('FillOval', window, color(iRings,:), CenterRectOnPointd(rect(iRings,:), cx, cy))
    Screen('FrameOval', window, strokeColor, CenterRectOnPointd(rect(iRings,:), cx, cy), strokeWidth)
end
%}

for iRings = 1:rings
    rect(iRings,:) = [0 0 size(iRings) size(iRings)];
    Screen('FrameOval', window, color(iRings,:), CenterRectOnPointd(rect(iRings,:), cx, cy), strokeWidth)
    if iRings == rings
        Screen('FillOval', window, color(iRings,:), CenterRectOnPointd(rect(iRings,:), cx, cy))
    end
end

%{
if numel(size)==2
    drawOuter = 1;
elseif numel(size)==1
    drawOuter = 0;
    size(2) = NaN;
else
    error('size must be a 1 or 2 element vector [inner outer]')
end

rect1 = [0 0 size(1) size(1)];
rect2 = [0 0 size(2) size(2)];

if drawOuter
    % outer ring
    Screen('FillOval', window, color(2,:), CenterRectOnPointd(rect2, cx, cy))
    Screen('FrameOval', window, strokeColor, CenterRectOnPointd(rect2, cx, cy), strokeWidth)
end
% inner dot
Screen('FillOval', window, color(1,:), CenterRectOnPointd(rect1, cx, cy))
Screen('FrameOval', window, strokeColor, CenterRectOnPointd(rect1, cx, cy), strokeWidth)

%}


