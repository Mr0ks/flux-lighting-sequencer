local Players=game:GetService("Players")
local root=script.Parent
local kit=root:WaitForChild("Kit").Value
local request=root:WaitForChild("Request")
local apply=root:WaitForChild("Apply")
local active={}
local cooldown={}
local serial=0
local function authorized(player)
	if game.CreatorType==Enum.CreatorType.User and player.UserId==game.CreatorId then return true end
	local options=require(kit.preferences.options)
	local whitelist=options[1]
	if not whitelist then return false end
	if table.find(whitelist.methods or {},"public") then return true end
	if table.find(whitelist.methods or {},"users") then
		for _,user in whitelist.details.users or {} do
			if tonumber(user)==player.UserId or tostring(user):lower()==player.Name:lower() then return true end
		end
	end
	local methods=whitelist.methods or {}
	local details=whitelist.details or {}
	if table.find(methods,"group") and details.group and (tonumber(details.group.id) or 0)>0 then
		local ok,result=pcall(function() return game:GetService("GroupService"):GetRolesInGroupAsync(player.UserId,details.group.id) end)
		if ok and result.IsMember then
			local required=tonumber(details.group.rank) or 0
			if required<=1 then return true end
			for _,role in result.Roles do if role.Rank>=required then return true end end
		end
	end
	local market=game:GetService("MarketplaceService")
	if table.find(methods,"gamepass") and (tonumber(details.gamepass) or 0)>0 then
		local ok,owns=pcall(function() return market:UserOwnsGamePassAsync(player.UserId,details.gamepass) end)
		if ok and owns then return true end
	end
	if table.find(methods,"asset") and (tonumber(details.asset) or 0)>0 then
		local ok,owns=pcall(function() return market:PlayerOwnsAssetAsync(player,details.asset) end)
		if ok and owns then return true end
	end
	return false
end
local function send(player,record,on)
	if player then apply:FireClient(player,record.fixture,record.effect,record.group,record.alias,on)
	else apply:FireAllClients(record.fixture,record.effect,record.group,record.alias,on) end
end
request.OnServerEvent:Connect(function(player,action,fixture,effect,group)
	if action=="ready" then for _,record in pairs(active) do send(player,record,true) end return end
	if not authorized(player) then return end
	local now=os.clock()
	if cooldown[player] and now-cooldown[player]<.08 then return end
	cooldown[player]=now
	if type(fixture)~="string" or not kit.fixtures.main:FindFirstChild(fixture) then return end
	if action=="kill" then
		for key,record in pairs(active) do if record.fixture==fixture then send(nil,record,false);active[key]=nil end end
		return
	end
	if action~="toggle" or type(effect)~="string" or #effect>100 or type(group)~="string" or #group>100 then return end
	local key=fixture.."\0"..group.."\0"..effect
	local record=active[key]
	if record then active[key]=nil;send(nil,record,false)
	else
		serial+=1
		record={fixture=fixture,effect=effect,group=group,alias="__GroupFixer_"..serial}
		active[key]=record
		send(nil,record,true)
	end
end)
Players.PlayerRemoving:Connect(function(player) cooldown[player]=nil end)
root:SetAttribute("ServerReady",true)
