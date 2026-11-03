-- riftkuro & seven (from the VFX plugin Arc)
local rgb = Color3.fromRGB

return {
	curves = {
		{ label = "Flat", points = { { 0, 1 }, { 1, 1 } } },
		{ label = "Fade Out", points = { { 0, 1 }, { 1, 0 } } },
		{ label = "Fade In", points = { { 0, 0 }, { 1, 1 } } },
		{ label = "Bell", points = { { 0, 0 }, { 0.2, 0.6 }, { 0.5, 1 }, { 0.8, 0.6 }, { 1, 0 } } },
		{ label = "Ease Out", points = { { 0, 1 }, { 0.25, 0.56 }, { 0.5, 0.25 }, { 0.75, 0.06 }, { 1, 0 } } },
		{ label = "Ease In", points = { { 0, 1 }, { 0.25, 0.94 }, { 0.5, 0.75 }, { 0.75, 0.44 }, { 1, 0 } } },
		{ label = "Pop", points = { { 0, 0 }, { 0.12, 1 }, { 0.3, 0.75 }, { 1, 0.6 } } },
		{ label = "Pulse", points = { { 0, 0 }, { 0.1, 1 }, { 0.3, 0.35 }, { 0.6, 0.12 }, { 1, 0 } } },
	},

	gradients = {
		{ label = "White", points = { { 0, rgb(255, 255, 255) }, { 1, rgb(255, 255, 255) } } },
		{ label = "Fire", points = { { 0, rgb(255, 244, 196) }, { 0.3, rgb(255, 170, 40) }, { 0.7, rgb(230, 60, 20) }, { 1, rgb(70, 16, 10) } } },
		{ label = "Ember", points = { { 0, rgb(255, 214, 120) }, { 0.5, rgb(255, 104, 28) }, { 1, rgb(110, 20, 8) } } },
		{ label = "Ice", points = { { 0, rgb(255, 255, 255) }, { 0.4, rgb(150, 220, 255) }, { 1, rgb(40, 110, 230) } } },
		{ label = "Energy", points = { { 0, rgb(255, 255, 255) }, { 0.35, rgb(120, 200, 255) }, { 1, rgb(110, 60, 255) } } },
		{ label = "Toxic", points = { { 0, rgb(240, 255, 170) }, { 0.5, rgb(110, 230, 60) }, { 1, rgb(18, 90, 40) } } },
		{ label = "Void", points = { { 0, rgb(230, 170, 255) }, { 0.5, rgb(130, 40, 210) }, { 1, rgb(18, 6, 40) } } },
		{ label = "Gold", points = { { 0, rgb(255, 250, 210) }, { 0.5, rgb(255, 200, 60) }, { 1, rgb(170, 90, 10) } } },
		{ label = "Smoke", points = { { 0, rgb(200, 200, 200) }, { 1, rgb(50, 50, 55) } } },
		{ label = "Rainbow", points = { { 0, rgb(255, 60, 60) }, { 0.2, rgb(255, 200, 40) }, { 0.4, rgb(80, 230, 90) }, { 0.6, rgb(60, 200, 255) }, { 0.8, rgb(110, 90, 255) }, { 1, rgb(255, 80, 220) } } },
	},

	smoothSamples = 4,
	simplifyTolerance = 0.02,
}
