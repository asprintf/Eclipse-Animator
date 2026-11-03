-- riftkuro & seven (from the VFX plugin Arc)
local configuration = require(script.Parent.Parent.Utility.configuration)
local Drawer = require(script.Parent.Drawer)
local TextureSprite = require(script.Parent.TextureSprite)

local TextureDrawer = Drawer.extend()

TextureDrawer.title = "Texture"
TextureDrawer.titles = { Mesh = "Mesh Flipbook" }
TextureDrawer.backdropText = "Backdrop: %s"
TextureDrawer.favouriteText = "Favourite"
TextureDrawer.favouritedText = "Favourited"
TextureDrawer.insertText = "Insert"
TextureDrawer.replaceText = "Replace"
TextureDrawer.backdrops = {
	{ name = "Dark", color = Color3.fromRGB(0, 0, 0), transparency = 0.5 },
	{ name = "Grey", color = Color3.fromRGB(128, 128, 128), transparency = 0 },
	{ name = "Light", color = Color3.fromRGB(236, 236, 236), transparency = 0 },
}

function TextureDrawer.new(frame: Frame, root: GuiObject, group: { any }, parts)
	local self = setmetatable({}, TextureDrawer)

	Drawer.init(self, frame, root, group, frame.Header.CloseTexture)

	self.catalog = parts.catalog
	self.marks = parts.marks
	self.inserters = parts.inserters
	self.player = parts.player
	self.preview = frame.Preview
	self.sprite = TextureSprite.new(frame.Preview)
	self.titleLabel = frame.Header.Title
	self.nameLabel = frame.TextureName
	self.kindLabel = frame.Kind
	self.infoLabel = frame.Info
	self.idBox = frame.AssetId
	self.targetLabel = frame.Target
	self.backdropButton = frame.Options.TextureBackdrop
	self.favouriteButton = frame.Options.FavouriteTexture
	self.insertButton = frame.Actions.InsertTexture
	self.insertNewButton = frame.Actions.InsertNewTexture
	self.entry = nil
	self.backdrop = 1
	self.actions = {}

	self:bind()
	self:applyBackdrop()

	return self
end

function TextureDrawer:bind()
	self:connect(self.insertButton.Activated, function()
		self:run("activate")
	end)

	self:connect(self.insertNewButton.Activated, function()
		self:run("insert")
	end)

	self:connect(self.favouriteButton.Activated, function()
		self:run("favourite")
	end)

	self:connect(self.backdropButton.Activated, function()
		self.backdrop = self.backdrop % #TextureDrawer.backdrops + 1
		self:applyBackdrop()
	end)

	self:connect(self.idBox.Focused, function()
		self.idBox.SelectionStart = 1
		self.idBox.CursorPosition = #self.idBox.Text + 1
	end)
end

function TextureDrawer:setActions(actions)
	self.actions = actions
end

function TextureDrawer:run(name: string)
	local action = self.actions[name]

	if action and self.entry then
		action(self.entry)
	end
end

function TextureDrawer:getEntry()
	return self.entry
end

function TextureDrawer:getInserter()
	return if self.entry then self.inserters[self.entry.kind] else nil
end

function TextureDrawer:getSprite()
	return self.sprite
end

function TextureDrawer:getBackdrop()
	return TextureDrawer.backdrops[self.backdrop]
end

function TextureDrawer:applyBackdrop()
	local backdrop = self:getBackdrop()

	self.preview.BackgroundColor3 = backdrop.color
	self.preview.BackgroundTransparency = backdrop.transparency
	self.backdropButton.Label.Text = string.format(TextureDrawer.backdropText, backdrop.name)
end

function TextureDrawer:refreshDetails()
	local entry = self.entry

	if not entry then
		return
	end

	local catalog = self.catalog
	local colors = configuration.Colors

	self.titleLabel.Text = TextureDrawer.titles[entry.kind] or TextureDrawer.title
	self.nameLabel.Text = entry.name
	self.kindLabel.Text = string.upper(catalog:describe(entry))
	self.kindLabel:SetAttribute("ThemeBg", if entry.frames > 1 then "MenuSel" else "Pnl")
	self.kindLabel.BackgroundColor3 = if entry.frames > 1 then colors.Light else colors.Tertiary
	self.infoLabel.Text = table.concat(catalog:getDetails(entry), "\n")
	self.idBox.Text = catalog:getIdText(entry)
end

function TextureDrawer:refresh()
	local entry = self.entry

	if not entry or not self:isOpen() then
		return
	end

	local colors = configuration.Colors
	local favourite = self.marks:isFavourite(entry.key)
	local inserter = self:getInserter()
	local replacing = inserter:isReplacing()

	self.favouriteButton:SetAttribute("ThemeBg", if favourite then "MenuSel" else "TopBtn")
	self.favouriteButton.BackgroundColor3 = if favourite then colors.Light else colors.Dark
	self.favouriteButton.Label.Text = if favourite then TextureDrawer.favouritedText else TextureDrawer.favouriteText
	self.insertButton.Label.Text = if replacing then TextureDrawer.replaceText else TextureDrawer.insertText
	self.insertNewButton.Visible = replacing
	self.targetLabel.Text = inserter:getTargetText()
end

function TextureDrawer:open(entry)
	self.entry = entry
	self:show(entry.key)
	self.sprite:setEntry(entry)
	self.player:play(self.sprite)
	self:refreshDetails()
	self:refresh()
end

function TextureDrawer:close()
	self.player:stop(self.sprite)
	self:hide()
end

function TextureDrawer:destroy()
	self.actions = {}
	Drawer.destroy(self)
	self.sprite:setEntry(nil)
	self.entry = nil
end

return TextureDrawer
