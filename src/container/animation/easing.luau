--!native
-- riftkuro

local require = require(script:FindFirstAncestor("container").requireModule)

local easing = {}

local defaults = require("defaults")
local bezier = require("bezier")

local pi = math.pi
local tau = math.pi * 2
local defaultOvershoot = 1.70158

local dynamicStyles = {
	Back = true,
	Bounce = true,
	Elastic = true,
}

local function finite(value, fallback)
	return type(value) == "number" and value == value and math.abs(value) < 1e4 and value
		or fallback
end

local function bezierAlpha(t, x1, y1, x2, y2)
	if t <= 0 then
		return 0
	end

	if t >= 1 then
		return 1
	end

	x1, y1, x2, y2 = finite(x1, 0.42), finite(y1, 0), finite(x2, 0.58), finite(y2, 1)

	x1, x2 = math.clamp(x1, 0, 1), math.clamp(x2, 0, 1)
	if x1 == y1 and x2 == y2 then
		return t
	end

	local u = bezier.parameter(t, x1, x2)
	return bezier.cubic(0, y1, y2, 1, u)
end

local fns = {}

function fns.SineIn(t)
	return 1 - math.cos(t * pi * 0.5)
end

function fns.SineOut(t)
	return math.sin(t * pi * 0.5)
end

function fns.SineInOut(t)
	return -(math.cos(pi * t) - 1) * 0.5
end

function fns.SineOutIn(t)
	if t < 0.5 then
		return fns.SineOut(t * 2) * 0.5
	end

	return fns.SineIn(t * 2 - 1) * 0.5 + 0.5
end

local function makePoly(power)
	local pIn = function(t)
		return math.pow(t, power)
	end

	local pOut = function(t)
		return 1 - math.pow(1 - t, power)
	end

	local pInOut = function(t)
		if t < 0.5 then
			return math.pow(2 * t, power) * 0.5
		end

		return 1 - math.pow(2 - 2 * t, power) * 0.5
	end

	local pOutIn = function(t)
		if t < 0.5 then
			return pOut(t * 2) * 0.5
		end

		return pIn(t * 2 - 1) * 0.5 + 0.5
	end

	return pIn, pOut, pInOut, pOutIn
end

for name, power in pairs({ Quad = 2, Cubic = 3, Quart = 4, Quint = 5, Sextic = 6 }) do
	local pIn, pOut, pInOut, pOutIn = makePoly(power)
	fns[name .. "In"] = pIn
	fns[name .. "Out"] = pOut
	fns[name .. "InOut"] = pInOut
	fns[name .. "OutIn"] = pOutIn
end

local expoMin = 2 ^ -10
local expoScale = 1 / (1 - expoMin)

function fns.ExpoIn(t)
	return (2 ^ (10 * (t - 1)) - expoMin) * expoScale
end

function fns.ExpoOut(t)
	return 1 - fns.ExpoIn(1 - t)
end

function fns.ExpoInOut(t)
	if t < 0.5 then
		return fns.ExpoIn(t * 2) * 0.5
	end

	return fns.ExpoOut(t * 2 - 1) * 0.5 + 0.5
end

function fns.ExpoOutIn(t)
	if t < 0.5 then
		return fns.ExpoOut(t * 2) * 0.5
	end

	return fns.ExpoIn(t * 2 - 1) * 0.5 + 0.5
end

function fns.CircIn(t)
	return 1 - math.sqrt(1 - t * t)
end

function fns.CircOut(t)
	local s = t - 1
	return math.sqrt(1 - s * s)
end

function fns.CircInOut(t)
	if t < 0.5 then
		local x = 2 * t
		return (1 - math.sqrt(1 - x * x)) * 0.5
	end

	local x = 2 * t - 2
	return (math.sqrt(1 - x * x) + 1) * 0.5
end

function fns.CircOutIn(t)
	if t < 0.5 then
		return fns.CircOut(t * 2) * 0.5
	end

	return fns.CircIn(t * 2 - 1) * 0.5 + 0.5
end

local function backIn(t, s)
	s = s or defaultOvershoot
	return t * t * ((s + 1) * t - s)
end

local function backOut(t, s)
	s = s or defaultOvershoot
	local x = t - 1
	return x * x * ((s + 1) * x + s) + 1
end

local function backInOut(t, s)
	s = (s or defaultOvershoot) * 1.525
	if t < 0.5 then
		local x = 2 * t
		return (x * x * ((s + 1) * x - s)) * 0.5
	end

	local x = 2 * t - 2
	return (x * x * ((s + 1) * x + s) + 2) * 0.5
end

local function backOutIn(t, s)
	if t < 0.5 then
		return backOut(t * 2, s) * 0.5
	end

	return backIn(t * 2 - 1, s) * 0.5 + 0.5
end

function fns.BackIn(t, params)
	return backIn(t, params and params.Overshoot)
end

function fns.BackOut(t, params)
	return backOut(t, params and params.Overshoot)
end

function fns.BackInOut(t, params)
	return backInOut(t, params and params.Overshoot)
end

function fns.BackOutIn(t, params)
	return backOutIn(t, params and params.Overshoot)
end

local function bounceOut(t)
	if t < 1 / 2.75 then
		return 7.5625 * t * t
	end

	if t < 2 / 2.75 then
		local x = t - 1.5 / 2.75
		return 7.5625 * x * x + 0.75
	end

	if t < 2.5 / 2.75 then
		local x = t - 2.25 / 2.75
		return 7.5625 * x * x + 0.9375
	end

	local x = t - 2.625 / 2.75
	return 7.5625 * x * x + 0.984375
end

local function bounceIn(t)
	return 1 - bounceOut(1 - t)
end

local function bounceInOut(t)
	if t < 0.5 then
		return bounceIn(t * 2) * 0.5
	end

	return bounceOut(t * 2 - 1) * 0.5 + 0.5
end

local function bounceOutIn(t)
	if t < 0.5 then
		return bounceOut(t * 2) * 0.5
	end

	return bounceIn(t * 2 - 1) * 0.5 + 0.5
end

fns.BounceIn = bounceIn
fns.BounceOut = bounceOut
fns.BounceInOut = bounceInOut
fns.BounceOutIn = bounceOutIn

local function elasticBlend(t, c, a, s, f)
	local cAbs = math.abs(c)
	local sAbs = math.abs(s)
	if a ~= 0 then
		f = f * (a / cAbs)
	else
		f = 0
	end

	if math.abs(t) < sAbs then
		local l = math.abs(t) / sAbs
		f = f * l + (1 - l)
	end

	return f
end

local function elasticInScaled(t, c, a, p)
	if t == 0 then
		return 0
	end

	if t == 1 then
		return c
	end

	a = a or 1
	p = (p and p ~= 0) and p or 0.3
	t = t - 1
	local s, f = nil, 1
	local cAbs = math.abs(c)
	if a < cAbs then
		s = p / 4
		f = elasticBlend(t, c, a, s, f)
		a = c
	else
		s = p / tau * math.asin(c / a)
	end

	return -f * (a * math.pow(2, 10 * t) * math.sin((t - s) * tau / p))
end

local function elasticOutScaled(t, c, a, p)
	if t == 0 then
		return 0
	end

	if t == 1 then
		return c
	end

	a = a or 1
	p = (p and p ~= 0) and p or 0.3
	local nt = -t
	local s, f = nil, 1
	local cAbs = math.abs(c)
	if a < cAbs then
		s = p / 4
		f = elasticBlend(nt, c, a, s, f)
		a = c
	else
		s = p / tau * math.asin(c / a)
	end

	return f * (a * math.pow(2, 10 * nt) * math.sin((nt - s) * tau / p)) + c
end

local function elasticIn(t, a, p)
	return elasticInScaled(t, 1, a, p)
end

local function elasticOut(t, a, p)
	return elasticOutScaled(t, 1, a, p)
end

local function elasticInOut(t, a, p)
	if t == 0 then
		return 0
	end

	a = a or 1
	p = (p and p ~= 0) and p or 0.45
	t = t * 2
	if t == 2 then
		return 1
	end

	t = t - 1
	local s, f = nil, 1
	if a < 1 then
		s = p / 4
		f = elasticBlend(t, 1, a, s, f)
		a = 1
	else
		s = p / tau * math.asin(1 / a)
	end

	if t < 0 then
		f = f * -0.5
		return f * (a * math.pow(2, 10 * t) * math.sin((t - s) * tau / p))
	end

	local nt = -t
	f = f * 0.5
	return f * (a * math.pow(2, 10 * nt) * math.sin((nt - s) * tau / p)) + 1
end

local function elasticOutIn(t, a, p)
	if t < 0.5 then
		return elasticOutScaled(t * 2, 0.5, a, p)
	end

	return elasticInScaled(t * 2 - 1, 0.5, a, p) + 0.5
end

function fns.ElasticIn(t, params)
	return elasticIn(t, params and params.Amplitude, params and params.Period)
end

function fns.ElasticOut(t, params)
	return elasticOut(t, params and params.Amplitude, params and params.Period)
end

function fns.ElasticInOut(t, params)
	return elasticInOut(t, params and params.Amplitude, params and params.Period)
end

function fns.ElasticOutIn(t, params)
	return elasticOutIn(t, params and params.Amplitude, params and params.Period)
end

local function resolveStyleName(style)
	local name
	if type(style) == "string" then
		name = style
	elseif typeof(style) == "EnumItem" then
		name = style.Name
	end

	if name == "Quadratic" then
		return "Quad"
	end

	if name == "Quartic" then
		return "Quart"
	end

	if name == "Quintic" then
		return "Quint"
	end

	if name == "Sinusoidal" then
		return "Sine"
	end

	if name == "Exponential" then
		return "Expo"
	end

	if name == "Circular" then
		return "Circ"
	end

	if name == "CubicV2" then
		return "Cubic"
	end

	return name
end

easing.styleName = resolveStyleName

local function resolveDirName(dir)
	if type(dir) == "string" then
		return dir
	end

	if typeof(dir) == "EnumItem" then
		return dir.Name
	end

	return nil
end

local function evaluate(alpha, keyData, unreversed)
	if keyData and keyData.Reversed and not unreversed then
		return 1 - easing.apply(1 - alpha, keyData, true)
	end

	if alpha <= 0 then
		return 0
	end

	if alpha >= 1 then
		return 1
	end

	local style = (keyData and keyData.EasingStyle) or defaults.EasingStyle
	if not style then
		return alpha
	end

	local styleName = resolveStyleName(style)
	if not styleName or styleName == "Linear" then
		return alpha
	end

	local nativePose = (keyData and keyData.NativePose)
		or typeof(style) == "EnumItem" and style.EnumType == Enum.PoseEasingStyle
	local direction = resolveDirName(keyData and keyData.EasingDirection) or "In"
	if styleName == "Constant" then
		if nativePose then
			if direction == "In" then
				return 1
			end

			if direction == "InOut" then
				return alpha >= 0.5 and 1 or 0
			end
		end

		return 0
	end

	if styleName == "Bezier" then
		local pts = (keyData and keyData.BezierPoints)
			or defaults.BezierPoints
			or { 0, 0.5, 0.5, 1 }
		return bezierAlpha(alpha, pts[1] or 0, pts[2] or 0.5, pts[3] or 0.5, pts[4] or 1)
	end

	local dir = (keyData and keyData.EasingDirection) or defaults.EasingDirection
	local dirName = resolveDirName(dir) or "In"

	if dirName == "Automatic" then
		dirName = dynamicStyles[styleName] and "Out" or "In"
	end

	if nativePose and styleName == "Cubic" then
		if dirName == "In" then
			dirName = "Out"
		elseif dirName == "Out" then
			dirName = "In"
		end
	end

	if nativePose and styleName == "Bounce" and dirName == "InOut" then
		return alpha < 0.5 and bounceIn(alpha * 2) * 0.5 or bounceIn(alpha * 2 - 1) * 0.5 + 0.5
	end

	if keyData and keyData.MoonEasing and styleName == "Expo" then
		local function incoming(t)
			return t == 0 and 0 or 2 ^ (10 * (t - 1)) - 0.001
		end

		local function outgoing(t)
			return t == 1 and 1 or 1.001 * (1 - 2 ^ (-10 * t))
		end

		if dirName == "In" then
			return incoming(alpha)
		end

		if dirName == "Out" then
			return outgoing(alpha)
		end

		if dirName == "OutIn" then
			return alpha < 0.5 and outgoing(alpha * 2) * 0.5 or incoming(alpha * 2 - 1) * 0.5 + 0.5
		end

		if dirName == "InOut" then
			return alpha < 0.5 and 0.5 * 2 ^ (10 * (alpha * 2 - 1)) - 0.0005
				or 0.50025 * (2 - 2 ^ (-10 * (alpha * 2 - 1)))
		end
	end

	local fn = fns[styleName .. dirName]
	if not fn then
		return alpha
	end

	return fn(alpha, keyData)
end

function easing.apply(alpha, keyData, unreversed)
	if type(alpha) ~= "number" or alpha ~= alpha then
		return 0
	end

	local value = evaluate(alpha, keyData, unreversed)
	if type(value) ~= "number" or value ~= value or math.abs(value) > 1e4 then
		return math.clamp(alpha, 0, 1)
	end

	return value
end

return easing
