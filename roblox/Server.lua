local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local DataStoreService = game:GetService("DataStoreService")
local HttpService = game:GetService("HttpService")

local root = script.Parent
local Config = require(root.Config)
local Shows = root.Shows
local remote = ReplicatedStorage:FindFirstChild("FluxlineSequencer") or Instance.new("RemoteEvent")
remote.Name = "FluxlineSequencer"
remote.Parent = ReplicatedStorage

local activeToken = 0
local playRequest = 0
local lastRequest = setmetatable({}, { __mode = "k" })
local pendingAudio = nil

local function allowed(player)
	if player.UserId == game.CreatorId then return true end
	return table.find(Config.Whitelist, player.UserId) ~= nil
end

local function findKit()
	for _, d in workspace:GetDescendants() do
		if d.Name == "flux kit" and d:FindFirstChild("kits") then
			return d.kits:FindFirstChild(Config.KitName)
		end
	end
end

-- Flux permits duplicate Model names. Physical order, not Model.Name, is the
-- only safe way to address an exact fixture exported by this package.
local function orderedModels(folder)
	local decorated = {}
	for originalIndex, child in folder:GetChildren() do
		if child:IsA("Model") then
			table.insert(decorated, { model = child, originalIndex = originalIndex })
		end
	end
	table.sort(decorated, function(a, b)
		local an, bn = tonumber(a.model.Name), tonumber(b.model.Name)
		if an and bn and an ~= bn then return an < bn end
		if an ~= nil and bn == nil then return true end
		if an == nil and bn ~= nil then return false end
		if a.model.Name ~= b.model.Name then return a.model.Name < b.model.Name end
		return a.originalIndex < b.originalIndex
	end)
	local models = {}
	for _, item in decorated do table.insert(models, item.model) end
	return models
end

local function fixtures(target, selection)
	local kind, selector = target:match("^([^:]+):([^:]+)")
	local kit = findKit()
	local main = kit and kit:FindFirstChild("fixtures") and kit.fixtures:FindFirstChild("main")
	local folder = main and main:FindFirstChild(kind)
	if not folder then return {} end
	local selected = {}
	for _, pair in selection or {} do
		local index = type(pair) == "table" and (pair[1] or pair.fixture or pair.index) or pair
		selected[tonumber(index)] = true
	end
	local matches = {}
	local useSelection = selection and #selection > 0
	for index, child in orderedModels(folder) do
		if (useSelection and selected[index])
			or (not useSelection and (
				selector == "all"
				or selector == "channel"
				or selector == "group"
				or tonumber(selector) == index
				or child.Name == selector
			)) then
			table.insert(matches, child)
		end
	end
	return matches
end

-- Native presets use the same remotes as Flux's panel. Ordinary timeline cues
-- use the shared Flux renderer on each client, preserving authored durations.
local nativeEffects = {}
local nativeMacros, nativePyro = {}, {}
local macroSerial = 0
local function macrosRunning()
	for _,macro in pairs(nativeMacros) do if not macro.complete then return true end end
	return false
end

local function nativeDirect()
	local kit=assert(findKit(), "Configured Flux kit is missing")
	return kit.components.remotes.direct
end

local effectSerial = 0
local function effectGroup(target)
	local encoded = tostring(target):match("^[^:]+:group:([^:]+)")
	if not encoded then return nil end
	return (encoded:gsub("%%(%x%x)", function(hex) return string.char(tonumber(hex, 16)) end))
end

local function releaseScopedEffect(effect)
	if effect.scoped then
		local functions = findKit().components.remotes.call.functions
		functions:FireAllClients("FluxShowsReleaseEffect", effect.fixture, effect.name)
	end
end


local function stopNativeMacros(kind, attributes)
	for id,macro in pairs(nativeMacros) do
		local overlap=not attributes or macro.hasEffects
		for attribute in pairs(attributes or {}) do if macro.attributes[attribute] then overlap=true end end
		if (not kind or kind==macro.fixture) and overlap then
			local remotes=findKit().components.remotes
			remotes.call.functions:FireAllClients("FluxShowsCancel",id)
			if #macro.effects>0 then remotes.direct.effects:FireAllClients(macro.effects,"off") end
			nativeMacros[id]=nil
		end
	end
end

local function stopNativePyro()
	for kind in pairs(nativePyro) do
		nativeDirect().pyrotechnics:FireAllClients("regular",{fixt=kind},{form="off"},"off")
	end
	table.clear(nativePyro)
end

local function installedPyroTypes()
	local kit=assert(findKit(),"Flux kit missing")
	local root=kit.fixtures.pyrotechnics
	local data=require(kit.Parent.Parent.components.scripts.shared).fixt.pyrotechnics.pyroData
	local result={}
	for _,folder in root:GetChildren() do
		local installed=false
		for _,item in folder:GetDescendants() do if item:IsA("ParticleEmitter") then installed=true;break end end
		local definition=data[folder.Name]
		if installed and folder.Name~="fireworks" and definition and definition.forms.on and definition.forms.off then
			table.insert(result,folder.Name)
		end
	end
	table.sort(result)
	return result
end

local function pyroCommand(value)
	local kind,form=tostring(value):match("^([^:]+):([^:]+)$")
	if form=="on" or form=="off" then return kind,form end
	return tostring(value),nil
end

local function checkPyro(kind)
	local kit=assert(findKit(),"Flux kit missing")
	assert(kind~="fireworks","Choose a specific native firework pattern; generic fireworks playback is not supported")
	assert(table.find(installedPyroTypes(),kind),"Pyro type is not installed: "..kind)
end

local function fixtureSelectionsOverlap(left, right)
	if type(left) ~= "table" or #left == 0 or type(right) ~= "table" or #right == 0 then
		return true
	end
	local selected = {}
	local function fixtureId(item)
		return tostring(type(item) == "table" and (item[1] or item.fixture or item.index) or item)
	end
	for _, item in left do selected[fixtureId(item)] = true end
	for _, item in right do
		if selected[fixtureId(item)] then return true end
	end
	return false
end

local function stopNativeEffects(kind, attributes, selection)
	local off, released={}, {}
	for key,effect in pairs(nativeEffects) do
		local overlaps=not attributes
		if attributes then
			for _,meta in effect.metas do if attributes[meta.attribute] then overlaps=true end end
		end
		if (not kind or kind==effect.fixture) and overlaps and fixtureSelectionsOverlap(selection, effect.selection) then
			table.insert(off,{effect.fixture,effect.name})
			table.insert(released,effect)
			nativeEffects[key]=nil
		end
	end
	if #off>0 then nativeDirect().effects:FireAllClients(off,"off") end
	for _, effect in released do releaseScopedEffect(effect) end
end

local function eventAttributes(event)
	local action=event.action
	if action=="level" or action=="intensity" or action=="brightness" or action=="flash" or action=="strobe" then
		return {["intensity"]=true,["beam intensity"]=event.channel~="gobo",["gobo intensity"]=event.channel~="beam"}
	elseif action=="color" then return {red=true,green=true,blue=true,hue=true}
	elseif action=="reset-position" then return {pan=true, tilt=true, spin=true, pitch=true}
	elseif action=="reset" then return nil end
	return {[action]=true}
end

local function nativeMetas(payload)
	assert(type(payload)=="table","Missing native preset payload")
	local result={}
	local function walk(value)
		if type(value)~="table" then return end
		if value.attribute or value.effect then table.insert(result,value);return end
		for _,child in pairs(value) do if type(child)=="table" then walk(child) end end
	end
	walk(payload.meta or (payload[2] and payload[2].meta))
	return result
end

local function beamModeTarget(event)
	local fixture, lane = tostring(event.target):match("^([^:]+):(.+)$")
	local kit = assert(findKit(), "Configured Flux kit is missing")
	local definitions = require(kit.Parent.Parent.components.scripts.shared).fixt
	local definition = fixture and definitions[fixture]
	assert(definition and definition.capabilities and definition.capabilities.beam,
		"Beam visibility is unavailable for " .. tostring(fixture))
	assert(event.value == 0 or event.value == 1, "Beam visibility must be 0 or 1.")
	if lane == "all" then return kit, fixture, "all 1" end
	local name = lane:match("^group:(.+)$")
	assert(name, "Use a whole fixture or Flux group track for beam visibility.")
	return kit, fixture, (name:gsub("%%(%x%x)", function(hex)
		return string.char(tonumber(hex, 16))
	end))
end

local function cueFailure(event, failure)
	return ("Cue '%s' at %.3fs on %s: %s"):format(tostring(event.label or event.action), tonumber(event.t) or 0, tostring(event.target), tostring(failure))
end

local function validateNativeShow(events)
	local scopes={}
	local function check(event, inheritedTarget)
		local target = event.target or inheritedTarget
		assert(event.outputChannel == nil or event.outputChannel == "beam" or event.outputChannel == "gobo" or event.outputChannel == "both", "Invalid light output")
		if event.action=="block" then
			for _,child in event.actions or {} do check(child, target) end
			return
		end
		if event.action=="brightness" then
			local value=tonumber(event.value)
			assert(value and value>=0 and value<=1,"Brightness must be between 0 and 1")
			return
		end
		local fader=tostring(event.action):match("^fader:(.+)$")
		if fader then
			local supported={dim=true,strobe=true,color=true,iris=true,move=true,spin=true,fade=true,zoom=true,width=true,beam=true,intensity=true}
			assert(supported[fader],"Unsupported Flux fader automation: "..fader)
			local value=tonumber(event.value)
			local maximum=fader=="strobe" and 600 or 100
			assert(value and value>=0 and value<=maximum,"Flux fader value is outside its supported range: "..fader)
			local from=event.automationFrom
			if from~=nil then assert(tonumber(from) and tonumber(from)>=0 and tonumber(from)<=maximum,"Flux fader start value is outside its supported range: "..fader) end
			return
		end
		if event.action == "beam-mode" and event.target then
			beamModeTarget(event)
			return
		end
		local scope=({["flux-effect"]="effects",["flux-position"]="positions",["flux-macro"]="macros"})[event.action]
		if scope then
			local native=assert(event.native,"Missing native preset data")
			if not scopes[scope] then
				scopes[scope]=DataStoreService:GetDataStore(Config.FluxDataStoreName,scope):GetAsync(Config.FluxShowKey) or {}
			end
			local targetFixture = tostring(target):match("^([^:]+):")
			local fixture = native.fixture or targetFixture
			if scope == "effects" then
				assert(fixture == targetFixture, "Flux effect fixture does not match its track.")
				local group = effectGroup(target)
				if group then
					if not scopes.groups then
						scopes.groups = DataStoreService:GetDataStore(Config.FluxDataStoreName, "groups"):GetAsync(Config.FluxShowKey) or {}
					end
					local groups = scopes.groups[fixture]
					assert(groups and groups[group] and type(groups[group].meta) == "table" and next(groups[group].meta),
						"Flux group is missing or empty: " .. fixture .. " / " .. group .. ". Refresh the sequencer's Flux import.")
					-- Native effects resolve their group in the game. Use that same membership for conflict checks.
					event.fluxEffectSelection = {}
					for _, member in pairs(groups[group].meta) do
						if type(member) == "table" and member[1] then
							table.insert(event.fluxEffectSelection, member[1])
						end
					end
					assert(#event.fluxEffectSelection > 0, "Flux group has no fixture IDs: " .. group)
					local functions = findKit().components.scripts["flux kit client"].modules.functions
					assert(functions:GetAttribute("FluxShowsGroupEffectsVersion") == 1, "Install the Flux group effect adapter before playing a group effect.")
				end
			end
			local installed=scopes[scope][fixture]
			assert(installed and installed[native.name],"Flux "..scope.." preset is missing: "..tostring(fixture).." / "..tostring(native.name)..". Refresh the sequencer's Flux import.")
			-- Use the current game preset for conflict ownership as well as execution.
			event.native=table.clone(native)
			event.native.payload=installed[native.name]
			if scope=="macros" then
				local functions=findKit().components.scripts["flux kit client"].modules.functions
				assert(functions:GetAttribute("FluxShowsMacroAdapterVersion")==1,"Install the Flux Shows native macro adapter before playing timed macros")
			end
		elseif event.action=="pyro" then
			local kind=pyroCommand(event.value)
			checkPyro(kind)
		elseif tostring(event.action):sub(1,5)=="flux-" then
			error("Native command is not verified for "..tostring(event.action))
		end
	end
	local failures = {}
	for _,event in events do
		local ok, failure = pcall(check, event)
		if not ok then table.insert(failures, cueFailure(event, failure)) end
	end
	assert(#failures == 0, table.concat(failures, "\n"))
end

local function apply(event, token, started)
	if event.action=="block" then
		for _,child in event.actions or {} do
			local nested=table.clone(child)
			for _,key in {"target","selection","module","channel","outputChannel"} do if nested[key]==nil then nested[key]=event[key] end end
			apply(nested,token,started)
		end
		return
	end
	if event.action == "beam-mode" then
		local kit, fixture, group = beamModeTarget(event)
		kit.components.remotes.call.functions:FireAllClients("mode", fixture, group, event.value == 1)
		return
	end
	local kind=tostring(event.target):match("^([^:]+):")
	assert(kind,"Invalid show target")
	if kind == "profile" and (event.action == "level" or event.action == "intensity" or event.action == "flash" or event.action == "strobe") then
		event = table.clone(event)
		local output = (event.channel == "beam" or event.channel == "gobo") and event.channel or event.outputChannel or "beam"
		event.channel = output ~= "both" and output or nil
	end
	-- Dim an active native effect through its brightness envelope; keep its clock running.
	if event.action=="level" or event.action=="intensity" or event.action=="flash" then
		for _,effect in pairs(nativeEffects) do
			if effect.fixture==kind and fixtureSelectionsOverlap(event.selection,effect.selection) then
				for _,meta in effect.metas do
					if meta.attribute=="intensity" or meta.attribute=="beam intensity" or meta.attribute=="gobo intensity" then
						event=table.clone(event)
						event.brightnessEnvelope=true
						if event.action~="flash" then event.action="brightness" end
						break
					end
				end
			end
			if event.brightnessEnvelope then break end
		end
	end
	local fader=tostring(event.action):match("^fader:(.+)$")
	if event.action~="flux-macro" and event.action~="brightness" and not event.brightnessEnvelope and not fader then stopNativeMacros(kind,event.action=="flux-effect" and nil or eventAttributes(event)) end
	if fader then
		local faderNames={dim="dim",strobe="strobe",color="color",iris="iris",move="movement",spin="spin",fade="fade",zoom="zoom",width="width",beam="beam",intensity="intensity"}
		local remoteFader=nativeDirect().faders
		local address={group=effectGroup(event.target) or "all 1",kind="presets",fader=assert(faderNames[fader], "Unsupported native fader"),fixt=kind}
		local finish=tonumber(event.value) or 0
		local initial=tonumber(event.automationFrom)
		local duration=math.max(0,tonumber(event.duration) or 0)
		local function send(value)
			if activeToken~=token then return end
			remoteFader:FireAllClients(address,math.round(value))
		end
		if initial and duration>0 then
			send(initial)
			task.spawn(function()
				local began=started or workspace:GetServerTimeNow()
				while activeToken==token do
					local progress=math.clamp((workspace:GetServerTimeNow()-began)/duration,0,1)
					send(initial+(finish-initial)*progress)
					if progress>=1 then break end
					task.wait(.05)
				end
			end)
		else
			send(finish)
		end
	elseif event.action=="flux-effect" then
		local native=assert(event.native,"Effect data missing")
		local fixture=native.fixture or kind
		local metas=nativeMetas(native.payload)
		local attributes={}
		for _,meta in metas do attributes[meta.attribute]=true end
		local group = effectGroup(event.target)
		local selection = group and event.fluxEffectSelection or nil
		stopNativeEffects(fixture,attributes,selection)
		remote:FireAllClients("nativeCancel",{kind=fixture,attributes=attributes,selection=selection})
		local name = native.name
		if group then
			local kit = findKit()
			local adapter = kit.components.scripts["flux kit client"].modules.functions
			assert(adapter:GetAttribute("FluxShowsGroupEffectsVersion") == 1, "Install the Flux group effect adapter before playing a group effect.")
			effectSerial += 1
			name = "__FluxShowsGroup_" .. effectSerial
			kit.components.remotes.call.functions:FireAllClients("FluxShowsScopeEffect", fixture, native.name, name, group)
		end
		local key=fixture.."\0"..name
		local effect={fixture=fixture,name=name,metas=metas,scoped=group~=nil,selection=selection}
		nativeEffects[key]=effect
		local ramp, curve = event.speedRamp, event.speedCurve
		local supported = {dim=true, strobe=true, color=true, iris=true, width=true, movement=true, spin=true}
		local speedFader
		for _, meta in metas do
			if supported[meta.speed] then speedFader = meta.speed; break end
		end
		local duration = math.max(.1, tonumber(event.duration) or 1)
		if type(curve) ~= "table" and type(ramp) == "table" then
			curve = {{0, ramp[1]}, {math.clamp((tonumber(ramp[3]) or 1)/duration, .001, 1), ramp[2]}}
			speedFader = fixture == "wash" and "dim" or nil
		end
		if type(curve) == "table" and #curve >= 2 and speedFader then
			local fader = nativeDirect().faders
			local address = {group="all 1", kind="presets", fader=speedFader, fixt=fixture}
			local function send(bpm)
				fader:FireAllClients(address, math.round(math.clamp(tonumber(bpm) or 60, 1, 300)))
			end
			send(curve[1][2])
			task.defer(function()
				local segment = 1
				while activeToken == token and nativeEffects[key] == effect do
					local progress = math.clamp((workspace:GetServerTimeNow()-started)/duration, 0, 1)
					while segment < #curve-1 and progress >= curve[segment+1][1] do segment += 1 end
					local left, right = curve[segment], curve[segment+1]
					local fraction = math.clamp((progress-left[1])/math.max(.000001,right[1]-left[1]),0,1)
					send(left[2]+(right[2]-left[2])*fraction)
					if progress >= right[1] and segment == #curve-1 then break end
					task.wait(.05)
				end
			end)
		end
		-- Preserve the native panel's speed and any authored speed automation.
		nativeDirect().effects:FireAllClients({{fixture,name}},"on")
		task.delay(math.max(0,(started or workspace:GetServerTimeNow())+(tonumber(event.duration) or 0)-workspace:GetServerTimeNow()),function()
			if activeToken==token and nativeEffects[key]==effect then
				nativeEffects[key]=nil
				nativeDirect().effects:FireAllClients({{fixture,name}},"off")
				releaseScopedEffect(effect)
			end
		end)
	elseif event.action=="flux-position" or event.action=="flux-macro" then
		local native=assert(event.native)
		local fixture=native.fixture or kind
		local attributes={}
		for _,meta in nativeMetas(native.payload) do if meta.attribute then attributes[meta.attribute]=true end end
		stopNativeEffects(fixture,attributes)
		remote:FireAllClients("nativeCancel",{kind=fixture,attributes=attributes})
		if event.action=="flux-macro" then
			stopNativeMacros(fixture,attributes)
			macroSerial+=1
			local id=tostring(token)..":"..macroSerial
			local effects={}
			for _,meta in nativeMetas(native.payload) do
				if type(meta.effect)=="table" and meta.effect[1] then table.insert(effects,{meta.fixture or fixture,meta.effect[1]}) end
			end
			nativeMacros[id]={fixture=fixture,attributes=attributes,effects=effects,hasEffects=#effects>0}
			findKit().components.remotes.call.functions:FireAllClients("FluxShowsMacro",id,fixture,native.name)
		else
			stopNativeMacros(fixture,attributes)
			findKit().components.remotes.call.functions:FireAllClients("position",fixture,native.name)
		end
	elseif event.action=="pyro" then
		local pyroKind,form=pyroCommand(event.value)
		checkPyro(pyroKind)
		if form=="on" then
			nativePyro[pyroKind]={}
			nativeDirect().pyrotechnics:FireAllClients("regular",{fixt=pyroKind},{form="on"},"on")
		elseif form=="off" then
			nativePyro[pyroKind]=nil
			nativeDirect().pyrotechnics:FireAllClients("regular",{fixt=pyroKind},{form="off"},"off")
		else
			local ownership={}
			nativePyro[pyroKind]=ownership
			nativeDirect().pyrotechnics:FireAllClients("regular",{fixt=pyroKind},{form="on"},"on")
			local duration=math.max(.05,tonumber(event.duration) or 1)
			task.delay(math.max(0,(started or workspace:GetServerTimeNow())+duration-workspace:GetServerTimeNow()),function()
				if activeToken==token and nativePyro[pyroKind]==ownership then
					nativePyro[pyroKind]=nil
					nativeDirect().pyrotechnics:FireAllClients("regular",{fixt=pyroKind},{form="off"},"off")
				end
			end)
		end
	elseif tostring(event.action):sub(1,5)=="flux-" then
		error("Native dispatch is not verified for "..tostring(event.action).."; cue was not approximated")
	else
		if event.action~="brightness" and not event.brightnessEnvelope then stopNativeEffects(kind,eventAttributes(event),event.selection) end
		remote:FireAllClients("nativeCue",{event=event,kitName=Config.KitName,started=started,token=token})
	end
end


local FIXTURE_CAPABILITIES = {
	profile = { "intensity", "color", "strobe", "pan", "tilt", "iris", "shutter", "spin", "beam intensity", "gobo intensity" },
	wash = { "intensity", "color", "strobe", "pan", "tilt", "iris", "shutter" },
	["magic blade"] = { "intensity", "color", "strobe", "pan", "tilt" },
	["magic panel"] = { "intensity", "color", "strobe", "pan", "tilt" },
	jdc1 = { "intensity", "color", "strobe", "tilt" },
	q7 = { "intensity", "color", "strobe" },
	laser = { "intensity", "color", "strobe", "pan", "tilt", "iris", "width", "spin", "pitch", "shutter" },
	line = { "intensity", "color", "strobe" },
	par = { "intensity", "color", "strobe", "shutter" },
	blinder = { "intensity" },
	atomic = { "intensity", "strobe" },
	display = { "intensity", "color", "strobe" },
	["follow spotlight"] = { "intensity", "color", "strobe", "pan", "tilt", "iris", "shutter" },
}

local function discoverPatch()
	local kit = findKit()
	local main = kit and kit:FindFirstChild("fixtures") and kit.fixtures:FindFirstChild("main")
	local patch = {}
	if not main then return patch end
	for _, folder in main:GetChildren() do
		if not folder:IsA("Folder") then continue end
		local models = orderedModels(folder)
		if #models == 0 then continue end
		local fixture = {
			type = folder.Name,
			count = #models,
			exact = true,
			ids = {},
			capabilities = FIXTURE_CAPABILITIES[folder.Name] or { "intensity", "color", "strobe" },
			channels = {},
		}
		for index, model in models do
			table.insert(fixture.ids, ("%d:%s"):format(index, model.Name))
		end
		local use = models[1]:FindFirstChild("use")
		local pixels = use and use:FindFirstChild("pixels")
		if pixels then
			for _, moduleFolder in pixels:GetChildren() do
				if not moduleFolder:IsA("Folder") then continue end
				local module = tonumber(moduleFolder.Name) or moduleFolder.Name
				local emitterCount = 0
				for _, item in moduleFolder:GetDescendants() do
					if item:IsA("Light") or item:IsA("Beam") then emitterCount += 1 end
				end
				if emitterCount == 0 then continue end
				local label = "Pixels"
				if folder.Name == "jdc1" and module == 2 then label = "Centre pixels"
				elseif folder.Name == "jdc1" and module == 3 then label = "Outer tube"
				else label = ("Pixels · module %s"):format(tostring(module)) end
				local allowed = {}
				for _, capability in fixture.capabilities do allowed[capability] = true end
				local capabilities = {}
				if allowed.intensity then table.insert(capabilities, "intensity") end
				if allowed.strobe then table.insert(capabilities, "strobe") end
				if allowed.color and not (folder.Name == "jdc1" and module == 3) then table.insert(capabilities, "color") end
				table.insert(fixture.channels, {
					id = tostring(module),
					module = module,
					label = label,
					emitterCount = emitterCount,
					capabilities = capabilities,
				})
			end
			table.sort(fixture.channels, function(a, b)
				return (tonumber(a.module) or math.huge) < (tonumber(b.module) or math.huge)
			end)
		end
		if folder.Name == "profile" then
			local lamps = use and use:FindFirstChild("lamps")
			for _, definition in {
				{ id = "beam", label = "Main beam", capabilities = { "intensity", "color", "strobe", "shutter", "beam intensity" } },
				{ id = "gobo", label = "Gobo projection", capabilities = { "intensity", "color", "strobe", "shutter", "gobo intensity" } },
			} do
				local root = lamps and lamps:FindFirstChild(definition.id)
				local emitterCount = 0
				if root then
					for _, item in root:GetDescendants() do
						if item:IsA("Light") or item:IsA("Beam") then emitterCount += 1 end
					end
				end
				if emitterCount > 0 then
					table.insert(fixture.channels, {
						id = definition.id,
						component = definition.id,
						module = 1,
						label = definition.label,
						emitterCount = emitterCount,
						capabilities = definition.capabilities,
					})
				end
			end
		end
		table.insert(patch, fixture)
	end
	table.sort(patch, function(a, b) return a.type < b.type end)
	return patch
end

local function exportFlux()
	local readOptions = Instance.new("DataStoreGetOptions")
	readOptions.UseCache = false
	local bundle = {
		format = "fluxline-datastore",
		version = 1,
		exportedAt = os.time(),
		source = {
			dataStore = Config.FluxDataStoreName,
			showKey = Config.FluxShowKey,
		},
		data = {},
	}
	for _, scope in Config.FluxScopes do
		local store = DataStoreService:GetDataStore(Config.FluxDataStoreName, scope)
		local ok, value = pcall(function()
			return store:GetAsync(Config.FluxShowKey, readOptions)
		end)
		if not ok then return false, ("Unable to read %s: %s"):format(scope, tostring(value)) end
		bundle.data[scope] = value or {}
	end
	bundle.patch = discoverPatch()
	bundle.pyrotechnics = installedPyroTypes()
	local ok, encoded = pcall(function() return HttpService:JSONEncode(bundle) end)
	if not ok then return false, "Unable to encode Flux data: " .. tostring(encoded) end
	return true, encoded
end

local function listShows()
	local result = {}
	for _, module in Shows:GetChildren() do
		if module:IsA("ModuleScript") then
			local ok, show = pcall(require, module)
			if ok and type(show) == "table" and type(show.events) == "table" then
				table.insert(result, { id = module.Name, name = show.name or module.Name, duration = show.duration or 0, bpm = show.bpm or 0 })
			end
		end
	end
	table.sort(result, function(a,b) return a.name < b.name end)
	return result
end

local function stop()
	playRequest += 1
	activeToken += 1
	pendingAudio = nil
	stopNativeMacros()
	stopNativeEffects()
	stopNativePyro()
	remote:FireAllClients("stopped")
end

local function play(player, id, temporaryShow, startOffset)
	if not allowed(player) then return end
	playRequest += 1
	local request = playRequest
	local show = temporaryShow
	if not show then
		local module = Shows:FindFirstChild(id)
		if not module or not module:IsA("ModuleScript") then return end
		local ok
		ok, show = pcall(require, module)
		if not ok or type(show) ~= "table" or type(show.events) ~= "table" then return end
	end
	startOffset = startOffset or 0
	if type(startOffset) ~= "number" or startOffset ~= startOffset or startOffset < 0
		or (startOffset > 0 and startOffset >= (tonumber(show.duration) or 0)) then
		remote:FireClient(player, "startTimeError", "Choose a start time before the show ends.")
		return
	end
	if #show.events > math.max(1, tonumber(Config.MaxShowEvents) or 10000) then
		warn(("Fluxline refused %s: %d events exceeds the configured limit"):format(id, #show.events))
		return
	end

	local valid, validationError = pcall(validateNativeShow, show.events)
	if request ~= playRequest then return end
	if not valid then
		stop()
		remote:FireClient(player,"playbackError",tostring(validationError))
		return
	end
	stop()
	local token = activeToken
	local songId = tostring(show.songId or ""):match("%d+")
	local hasAudio = songId ~= nil
	local requestId = nil
	if hasAudio then
		requestId = HttpService:GenerateGUID(false)
		pendingAudio = { id = requestId, ready = {}, failed = {}, requester = player }
		remote:FireAllClients("prepareAudio", {
			id = id,
			name = show.name or id,
			songId = songId,
			requestId = requestId,
		})
		local deadline = os.clock() + math.max(10, tonumber(Config.AudioReadyTimeout) or 10)
		while activeToken == token and os.clock() < deadline do
			local waiting = false
			for _, listener in Players:GetPlayers() do
				if not pendingAudio.ready[listener] and not pendingAudio.failed[listener] then
					waiting = true
					break
				end
			end
			if not waiting or pendingAudio.failed[player] then break end
			RunService.Heartbeat:Wait()
		end
		if activeToken ~= token then return end
		if not pendingAudio or not pendingAudio.ready[player] then
			stop()
			remote:FireClient(player,"playbackError","Audio could not load. Check the song's permission for this experience, then try again.")
			return
		end
	end

	local events = table.clone(show.events)
	local authoredOrder = {}
	for index, event in events do
		authoredOrder[event] = index
	end
	table.sort(events, function(a, b)
		local aTime, bTime = tonumber(a.t) or 0, tonumber(b.t) or 0
		if aTime == bTime then return authoredOrder[a] < authoredOrder[b] end
		return aTime < bTime
	end)

	local launchAt = workspace:GetServerTimeNow() + math.max(.05, tonumber(Config.AudioStartLeadTime) or .2)
	local started = launchAt - startOffset
	remote:FireAllClients("playing", {
		id = id,
		name = show.name or id,
		started = started,
		launchAt = launchAt,
		duration = show.duration or 0,
		songId = songId,
		requestId = requestId,
	})

	task.spawn(function()
		while activeToken == token and workspace:GetServerTimeNow() < launchAt do
			RunService.Heartbeat:Wait()
		end
		local nextEvent = 1
		while nextEvent <= #events and (tonumber(events[nextEvent].t) or 0) < startOffset do
			nextEvent += 1
		end
		while activeToken == token and nextEvent <= #events do
			local showTime = math.max(0, workspace:GetServerTimeNow() - started)
			while nextEvent <= #events and (tonumber(events[nextEvent].t) or 0) <= showTime do
				local event = events[nextEvent]
				local success, failure = pcall(apply, event, token, started + (tonumber(event.t) or 0))
				if not success then
					stop()
					local message = cueFailure(event, failure)
					remote:FireAllClients("playbackError", message)
					warn("Flux Shows stopped: " .. message)
					return
				end
				nextEvent += 1
			end
			RunService.Heartbeat:Wait()
		end
		local endsAt = started + math.max(0, tonumber(show.duration) or 0)
		for _, event in events do endsAt = math.max(endsAt, started + (tonumber(event.t) or 0) + (tonumber(event.duration) or 0)) end
		while activeToken == token and (workspace:GetServerTimeNow() < endsAt or macrosRunning()) do RunService.Heartbeat:Wait() end
		if activeToken == token then stop() end
	end)
end

local function resetAllFixtures(player)
	local kit = findKit()
	local fixtures = kit and kit:FindFirstChild("fixtures")
	local main = fixtures and fixtures:FindFirstChild("main")
	if not main then
		remote:FireClient(player, "playbackError", "Flux fixture patch could not be found.")
		return
	end
	stop()
	local resetToken = activeToken
	-- The GUI can have effects running that weren't started by a show.
	local ok, presets = pcall(function()
		return DataStoreService:GetDataStore(Config.FluxDataStoreName, "effects"):GetAsync(Config.FluxShowKey)
	end)
	if activeToken ~= resetToken then return end
	if ok and type(presets) == "table" then
		local effects = {}
		for _, folder in main:GetChildren() do
			if folder:FindFirstChildWhichIsA("Model") then
				for name in pairs(presets[folder.Name] or {}) do
					table.insert(effects, {folder.Name, name})
				end
			end
		end
		if #effects > 0 then nativeDirect().effects:FireAllClients(effects, "off") end
	elseif not ok then
		warn("Flux Shows could not clear panel effects during reset:", presets)
	end
	for _, folder in main:GetChildren() do
		if folder:FindFirstChildWhichIsA("Model") then
			remote:FireAllClients("nativeCue", {
				kitName = Config.KitName,
				token = resetToken,
				event = {target=folder.Name..":all", action="reset", value=0, duration=0, resetMoveTime=.85},
			})
		end
	end
end

local function decodeTemporaryShow(payload)
	assert(type(payload) == "string" and #payload <= 512000, "Temporary show data must be under 512 KB.")
	local show = HttpService:JSONDecode(payload)
	assert(type(show) == "table" and type(show.events) == "table", "Invalid show data.")
	assert(type(show.duration) == "number" and show.duration > 0 and show.duration <= 14400, "Invalid show duration.")
	assert(show.songId == nil or show.songId == "" or (type(show.songId) == "string" and show.songId:match("^%d+$")), "Invalid Roblox audio ID.")
	show.name = type(show.name) == "string" and show.name:sub(1, 80) or "Temporary show"
	local remaining = tonumber(Config.MaxShowEvents) or 10000
	local function check(cue, depth, nested)
		remaining -= 1
		assert(remaining >= 0 and depth <= 8, "Temporary show has too many cue actions.")
		assert(type(cue) == "table" and type(cue.action) == "string", "Invalid cue action.")
		if not nested then
			assert(type(cue.t) == "number" and cue.t >= 0 and cue.t <= show.duration, "Cue is outside the show duration.")
			assert(type(cue.target) == "string", "Cue target is missing.")
		end
		local seconds = cue.duration or 0
		assert(type(seconds) == "number" and seconds >= 0 and seconds <= 14400, "Invalid cue duration.")
		if cue.action == "block" then
			assert(type(cue.actions) == "table", "Invalid cue block.")
			for _, child in ipairs(cue.actions) do check(child, depth + 1, true) end
		end
	end
	for i, cue in pairs(show.events) do
		assert(type(i) == "number" and i >= 1 and i <= #show.events, "Invalid cue list.")
		check(cue, 0, false)
	end
	return show
end

remote.OnServerEvent:Connect(function(player, action, value)
	if type(action) ~= "string" then return end
	if action == "audioFailed" then
		if pendingAudio and tostring(value) == pendingAudio.id then pendingAudio.failed[player] = true end
		return
	end
	if action == "audioReady" then
		if pendingAudio and tostring(value) == pendingAudio.id then
			pendingAudio.ready[player] = true
		end
		return
	end
	if not allowed(player) then return end
	if action == "nativeMacroFinished" then
		local macro = nativeMacros[tostring(value)]
		if macro then macro.complete = true end
		return
	end
	if action == "nativeFault" then
		if type(value) == "table" and value.token == activeToken then
			stop()
			remote:FireAllClients("playbackError", tostring(value.message):sub(1,300))
		end
		return
	end
	local now = os.clock()
	local cooldown = math.max(0, tonumber(Config.RemoteCooldown) or .08)
	if lastRequest[player] and now - lastRequest[player] < cooldown then return end
	lastRequest[player] = now
	if action == "list" then remote:FireClient(player, "shows", listShows())
	elseif action == "play" then
		if type(value) == "table" then
			play(player, tostring(value.id), nil, value.offset)
		else
			play(player, tostring(value))
		end
	elseif action == "playTemporary" then
		local payload = type(value) == "table" and value.payload or value
		local offset = type(value) == "table" and value.offset or nil
		local ok, show = pcall(decodeTemporaryShow, payload)
		if ok then
			play(player, "temporary", show, offset)
		else
			remote:FireClient(player, "temporaryError", tostring(show))
		end
	elseif action == "resetAllFixtures" then resetAllFixtures(player)
	elseif action == "stop" then stop()
	elseif action == "export" then
		local ok, result = exportFlux()
		remote:FireClient(player, "exportResult", ok and { ok = true, json = result } or { ok = false, error = result })
	end
end)

Players.PlayerAdded:Connect(function(player) if allowed(player) then remote:FireClient(player, "authorized") end end)
