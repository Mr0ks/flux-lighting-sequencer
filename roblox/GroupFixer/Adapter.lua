-- Native Flux 4.08 integration. No fixture properties or waveforms are replaced.
local root=script.Parent
local request=root:WaitForChild("Request")
local apply=root:WaitForChild("Apply")
local installed=setmetatable({},{__mode="k"})

return function(exported)
	if installed[exported] then return exported end
	installed[exported]=true
	local init=exported.init
	exported.init=function(context,state,...)
		local result=table.pack(init(context,state,...))
		local engine=exported.fx
		assert(engine and engine.run and engine.halt,"Flux groupfixer: native effect engine unavailable")
		local selections=setmetatable({},{__mode="k"})
		local bound=setmetatable({},{__mode="k"})
		local buttons={}
		local active={}
		local function validGroup(fixture,group)
			return type(group)=="string" and state.groups[fixture] and state.groups[fixture][group]~=nil
		end
		local function selected(gui,fixture)
			local group=selections[gui] and selections[gui][fixture] or "all 1"
			return validGroup(fixture,group) and group or nil
		end
		local function fixtureFromGui(gui)
			local board=gui:FindFirstChild("board")
			if not board then return end
			local utility=board:FindFirstChild("utilities")
			local groups=utility and utility:FindFirstChild("groups")
			local title=groups and groups:FindFirstChild("title")
			local text=title and title.Text:gsub("<[^>]*>",""):lower() or ""
			for fixture in pairs(state.groups) do if text==fixture or text:find(fixture,1,true) then return fixture end end
			local main=board:FindFirstChild("main")
			if main then for _,frame in main:GetChildren() do if frame:IsA("GuiObject") and frame.Visible and state.groups[frame.Name] then return frame.Name end end end
		end
		local function refresh()
			for button,record in pairs(buttons) do
				if button.Parent then
					local group=selected(record.gui,record.fixture)
					local key=record.fixture.."\0"..tostring(group).."\0"..record.effect
					button.BackgroundTransparency=active[key] and .8 or 1
				end
			end
		end
		local function pick(gui,group,localOnly)
			local fixture=fixtureFromGui(gui)
			if not fixture or not validGroup(fixture,group) then return end
			for _,other in pairs(state.guis) do
				if not localOnly or other==gui then
					selections[other]=selections[other] or {}
					selections[other][fixture]=group
				end
			end
			root:SetAttribute("LastSelectedFixture",fixture)
			root:SetAttribute("LastSelectedGroup",group)
			refresh()
		end
		local function bind(gui,button)
			if not button:IsA("GuiButton") or bound[button] then return end
			local path=button:GetFullName()
			if path:find(".utilities.groups.holster.scroll.",1,true) then
				bound[button]=true
				local function name()
					local row=button
					while row.Parent and row.Parent.Name~="scroll" do row=row.Parent end
					return row.Name
				end
				button.MouseButton1Down:Connect(function() pick(gui,name(),false) end)
				button.MouseButton2Down:Connect(function() pick(gui,name(),true) end)
				return
			end
			local fixture,effect=path:match("%.main%.(.-)%.pools%.editables%.effects%.scroll%.(.-)%.fill$")
			if fixture and effect then
				bound[button]=true
				local overlay=Instance.new("TextButton")
				overlay.Name="GroupFixerHitbox"
				overlay.Size=button.Size
				overlay.Position=button.Position
				overlay.AnchorPoint=button.AnchorPoint
				overlay.Rotation=button.Rotation
				overlay.Text=""
				overlay.AutoButtonColor=false
				overlay.BackgroundColor3=Color3.new(1,1,1)
				overlay.BackgroundTransparency=1
				overlay.BorderSizePixel=0
				overlay.ZIndex=button.ZIndex+1
				buttons[overlay]={gui=gui,fixture=fixture,effect=effect}
				overlay.Activated:Connect(function()
					local group=selected(gui,fixture)
					if not group then warn("Flux groupfixer: select an existing group first");return end
					request:FireServer("toggle",fixture,effect,group)
				end)
				-- A separate sibling prevents the native unscoped click from firing too.
				button.Interactable=false
				overlay.Parent=button.Parent
			elseif button.Name=="kill" then
				local kind=path:match("%.main%.([^%.]+)%.")
				if kind then bound[button]=true;button.MouseButton1Down:Connect(function() request:FireServer("kill",kind) end) end
			end
		end
		local function scoped(preset,fixture,group)
			local function copy(value)
				if type(value)~="table" then return value end
				local result={} for k,v in pairs(value) do result[k]=copy(v) end
				if result.attribute then
					assert(not result.fixture or result.fixture==fixture,"Effect contains another fixture type")
					result.group=group
				end
				return result
			end
			local result=copy(preset);result.hide=true;return result
		end
		apply.OnClientEvent:Connect(function(fixture,effect,group,alias,on)
			if not state.effects[fixture] or not validGroup(fixture,group) then return end
			local key=fixture.."\0"..group.."\0"..effect
			local ok,err=pcall(function()
				if on then
					local preset=assert(state.effects[fixture][effect],"Missing native effect "..effect)
					state.effects[fixture][alias]=scoped(preset,fixture,group)
					engine.run(fixture,alias)
					active[key]=true
				else
					engine.halt(fixture,alias)
					state.effects[fixture][alias]=nil
					active[key]=nil
				end
			end)
			if not ok then warn("Flux groupfixer:",err) end
			root:SetAttribute("LastAppliedGroup",group)
			root:SetAttribute("LastAppliedEffect",effect)
			refresh()
		end)
		task.defer(function()
			for _,gui in pairs(state.guis) do
				gui.DescendantAdded:Connect(function(button) bind(gui,button) end)
				for _,button in gui:GetDescendants() do bind(gui,button) end
			end
			request:FireServer("ready")
			root:SetAttribute("ClientReady",true)
		end)
		return table.unpack(result,1,result.n)
	end
	return exported
end
