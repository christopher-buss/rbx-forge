-- Full shipped modules run against a deterministic Studio/API model.
local function noop() end
local now = 0
local sleepers = {}
local function resume(thread)
	local ok, err = coroutine.resume(thread)
	assert(ok, err)
end
local tasks = {
	spawn = function(callback)
		local thread = coroutine.create(callback)
		resume(thread)
		return thread
	end,
	wait = function(seconds)
		table.insert(sleepers, { thread = coroutine.running(), due = now + seconds })
		coroutine.yield()
	end,
}
tasks.defer = tasks.spawn
local function advance(seconds)
	now += seconds
	local pending = sleepers
	sleepers = {}
	for _, sleeper in pending do
		if sleeper.due <= now then
			resume(sleeper.thread)
		else
			table.insert(sleepers, sleeper)
		end
	end
end
local Promise = {}
Promise.__index = Promise
function Promise.new(executor)
	local self = setmetatable({ state = "pending", handlers = {} }, Promise)
	if executor then
		tasks.spawn(function()
			local ok, err = pcall(executor, function(value)
				self:resolve(value)
			end, function(value)
				self:reject(value)
			end)
			if not ok then
				self:reject(err)
			end
		end)
	end
	return self
end
function Promise:andThen(success, failure)
	local following = Promise.new()
	local function run()
		if self.state == "cancelled" or following.state == "cancelled" then
			return
		end
		local callback = if self.state == "resolved" then success else failure
		if callback then
			local ok, result = pcall(callback, self.value)
			if ok then
				following:resolve(result)
			else
				following:reject(result)
			end
		elseif self.state == "resolved" then
			following:resolve(self.value)
		else
			following:reject(self.value)
		end
	end
	if self.state == "pending" then
		table.insert(self.handlers, run)
	else
		run()
	end
	return following
end
function Promise:catch(callback)
	return self:andThen(nil, callback)
end
function Promise:cancel()
	self.state = "cancelled"
end
function Promise:await()
	assert(self.state ~= "pending", "the harness awaits settled promises only")
	return self.state == "resolved", self.value
end
function Promise.try(callback)
	return Promise.new(function(resolve)
		resolve(callback())
	end)
end
local function resolved(value)
	local promise = Promise.new()
	promise:resolve(value)
	return promise
end
local function rejected(value)
	local promise = Promise.new()
	promise:reject(value)
	return promise
end
-- Resolve/reject are also instance methods; Lua dispatches both through this table.
Promise.resolve = function(self, value)
	if getmetatable(self) ~= Promise then
		return resolved(self)
	end
	if self.state ~= "pending" then
		return
	end
	if type(value) == "table" and value.andThen then
		value
			:andThen(function(result)
				self:resolve(result)
			end)
			:catch(function(err)
				self:reject(err)
			end)
		return
	end
	self.state = "resolved"
	self.value = value
	for _, callback in self.handlers do
		callback()
	end
end
Promise.reject = function(self, value)
	if getmetatable(self) ~= Promise then
		return rejected(self)
	end
	if self.state ~= "pending" then
		return
	end
	self.state = "rejected"
	self.value = value
	for _, callback in self.handlers do
		callback()
	end
end

local function signal()
	local listeners = {}
	return {
		Connect = function(_, callback)
			local entry = { callback = callback, alive = true }
			table.insert(listeners, entry)
			return {
				Disconnect = function()
					entry.alive = false
				end,
			}
		end,
		Fire = function(_, value)
			for _, entry in listeners do
				if entry.alive then
					entry.callback(value)
				end
			end
		end,
	}
end
local function node(name)
	return setmetatable({ name = name }, {
		__index = function(self, key)
			local child = node(key)
			rawset(self, key, child)
			return child
		end,
	})
end
local root = node("Rojo")
local scriptNode = node("App")
scriptNode.FindFirstAncestor = function()
	return root
end
local edit = true
local playtestUrl
local existing
-- Rojo 7.8.1 and later listen for a change of the place's ids.
local idSignals = {}
local world = {
	Name = "Untitled",
	PlaceId = 0,
	GameId = 0,
	GetPropertyChangedSignal = function(_, property)
		idSignals[property] = idSignals[property] or signal()
		return idSignals[property]
	end,
	ChildAdded = signal(),
	FindFirstChild = function(_, _)
		return existing
	end,
}
local services = setmetatable({}, {
	__index = function(self, key)
		local value = { GetPropertyChangedSignal = signal, OnUndo = signal(), OnRedo = signal() }
		rawset(self, key, value)
		return value
	end,
})
services.RunService = {
	IsEdit = function()
		return edit
	end,
	IsRunning = function()
		return not edit
	end,
	IsStudio = function()
		return true
	end,
	IsServer = function()
		return true
	end,
}
services.StudioService = {
	GetUserId = function()
		return 42
	end,
	GetPropertyChangedSignal = signal,
}
services.ChangeHistoryService.TryBeginRecording = function()
	return false
end
services.Selection.Get = function()
	return {}
end
services.Selection.Set = noop
services.Players.GetPlayers = function()
	return {}
end
services.ServerStorage.FindFirstChild = function()
	return nil
end
world.GetService = function(_, name)
	return services[name]
end
local settings = {
	priorEndpoints = { ["0"] = { host = "old", port = "9", projectName = "Foreign" } },
	autoReconnect = true,
	twoWaySync = false,
}
local httpRequests = {}
local httpFailure
local reconcileName
local reconcileValue
local emptyDiff = false
local appClass
local modules = {
	Dictionary = {
		merge = function(left, right)
			local value = table.clone(left)
			for key, item in right do
				value[key] = item
			end
			return value
		end,
	},
	Promise = Promise,
	Roact = {
		Component = {
			extend = function()
				appClass = {}
				return appClass
			end,
		},
		createElement = function(component, props, children)
			return { component = component, props = props or {}, children = children or {} }
		end,
		createBinding = function(value)
			local binding = {
				getValue = function()
					return value
				end,
			}
			return binding, function(nextValue)
				value = nextValue
			end
		end,
	},
	Assets = { Images = {} },
	Log = setmetatable({}, {
		__index = function()
			return noop
		end,
	}),
	strict = function(_, value)
		return value
	end,
	t = {
		table = true,
		boolean = true,
		string = true,
		optional = function(value)
			return value
		end,
		strictInterface = function()
			return function()
				return true
			end
		end,
	},
	Settings = {
		get = function(_, key)
			return settings[key]
		end,
		set = function(_, key, value)
			settings[key] = value
		end,
		onChanged = function()
			return noop
		end,
	},
	preloadAssets = noop,
	Version = {
		getUpdateMessage = noop,
		display = function()
			return "7.7.1"
		end,
	},
	Theme = { StudioProvider = {} },
	Tooltip = { Provider = {} },
	StudioPluginContext = { Provider = {} },
	timeUtil = {
		elapsedToText = function()
			return "one minute ago"
		end,
	},
	PatchSet = {
		newEmpty = function()
			return { added = {}, removed = {}, updated = {} }
		end,
		isEmpty = function(patch)
			return next(patch.added) == nil and next(patch.removed) == nil and next(patch.updated) == nil
		end,
	},
	PatchTree = { build = noop, updateMetadata = noop },
	Timer = { start = noop, stop = noop },
	Fmt = { debugify = noop },
	InstanceMap = {
		new = function()
			return { fromInstances = {}, fromIds = {}, stop = noop }
		end,
	},
	ChangeBatcher = {
		new = function()
			return { stop = noop }
		end,
	},
	Reconciler = {
		new = function()
			return {
				hydrate = function(_, instances)
					reconcileValue = instances.probe
				end,
				diff = function()
					return true,
						{
							added = {},
							removed = {},
							updated = if emptyDiff then {} else { { id = "root", changedName = reconcileName } },
						}
				end,
				applyPatch = function()
					world.Name = reconcileName
					world.probe = reconcileValue
					return { added = {}, removed = {}, updated = {} }
				end,
			}
		end,
	},
	Http = {
		get = function(url)
			if httpFailure == "throw" then
				error("synchronous HTTP setup error")
			end
			table.insert(httpRequests, url)
			return if httpFailure == "reject" then Promise.reject("HTTP denied") else Promise.resolve({ code = 204 })
		end,
	},
}
local environment = setmetatable({
	game = world,
	workspace = {
		GetAttribute = function()
			return playtestUrl
		end,
		SetAttribute = noop,
	},
	script = scriptNode,
	require = function(ref)
		return modules[ref.name] or {}
	end,
	Enum = {
		WebStreamClientState = { Connecting = "Connecting", Open = "Open", Error = "Error", Closed = "Closed" },
		InitialDockState = { Right = "Right" },
		ZIndexBehavior = { Sibling = "Sibling" },
	},
	Vector2 = {
		new = function(x, y)
			return { x, y }
		end,
	},
	task = tasks,
	os = {
		clock = function()
			return now
		end,
		time = function()
			return 123
		end,
	},
	DateTime = {
		now = function()
			return {
				UnixTimestamp = 123,
				FormatLocalTime = function()
					return "12:00"
				end,
			}
		end,
	},
	Instance = {
		new = function()
			return { Event = signal(), Destroy = noop }
		end,
	},
}, { __index = getfenv() })
local function loadModule(source, name)
	local chunk, err = loadstring(source, name)
	assert(chunk, err)
	setfenv(chunk, environment)
	return chunk()
end
local Session = loadModule([====[__SESSION_SOURCE__]====], "ServeSession")
modules.ServeSession = Session
local apiConnect = Promise.new()
local apiRead = Promise.new()
local currentApi
local stream
local reads = 0
local connects = 0
local apiUrls = {}
local connectQueue = {}
local serverInfo = {}
modules.ApiContext = {
	new = function(url)
		connects += 1
		table.insert(apiUrls, url)
		currentApi = {
			__baseUrl = url,
			connect = function()
				return table.remove(connectQueue, 1) or apiConnect
			end,
			read = function()
				reads += 1
				return apiRead
			end,
			setMessageCursor = noop,
			connectWebSocket = function(self)
				self.__wsClient = { ConnectionState = "Connecting" }
				stream = Promise.new()
				return stream
			end,
			info = function()
				return Promise.resolve(serverInfo)
			end,
			disconnect = noop,
		}
		return currentApi
	end,
}
loadModule([====[__APP_SOURCE__]====], "App")
appClass.__index = appClass
local function app()
	local self = setmetatable({ state = {}, props = {} }, appClass)
	self.setState = function(_, changes)
		if type(changes) == "function" then
			changes = changes(self.state)
		end
		for key, value in changes do
			self.state[key] = value
		end
	end
	self.claimSyncLock = function()
		return true
	end
	self.releaseSyncLock = noop
	self.startSyncReminderPolling = noop
	self.stopSyncReminderPolling = noop
	self:init()
	return self
end
local callbackUrl = "http://localhost:50000/ready/"
	.. string.rep("a", 64)
	.. "?projectName=Game%40worktree&sessionId=launch"
local function marker(attributes, archivable, className)
	local values = attributes
		or {
			Host = "localhost",
			Port = "34872",
			SessionId = "launch",
			ProjectName = "Game@worktree",
			ReadyUrl = callbackUrl,
		}
	local result = {
		Name = "ROJO_OPEN_42",
		Archivable = archivable or false,
		destroyed = false,
		IsA = function(_, class)
			return class == (className or "Configuration")
		end,
		GetAttribute = function(_, key)
			return values[key]
		end,
	}
	result.Destroy = function()
		result.destroyed = true
	end
	return result
end
local function reset()
	apiConnect = Promise.new()
	apiRead = Promise.new()
	httpRequests = {}
	reads = 0
	connects = 0
	httpFailure = nil
	existing = nil
	edit = true
	sleepers = {}
	now = 0
	world.ChildAdded = signal()
	world.Name = "Untitled"
	world.probe = "saved"
	apiUrls = {}
	connectQueue = {}
	playtestUrl = nil
	settings.autoConnectPlaytestServer = false
	emptyDiff = false
	settings.confirmationBehavior = "Initial"
	settings.showNotifications = true
	settings.syncReminderMode = "None"
	settings.priorEndpoints = { ["0"] = { host = "old", port = "9", projectName = "Foreign" } }
end
local function server(projectName, sessionId)
	reconcileName = projectName or "Game@worktree"
	apiConnect:resolve({
		projectName = projectName or "Game@worktree",
		sessionId = sessionId or "launch",
		rootInstanceId = "root",
	})
end
local function initialSync(value)
	apiRead:resolve({ messageCursor = 1, instances = { probe = value or "initial" } })
end
local function openStream()
	currentApi.__wsClient.ConnectionState = "Open"
	advance(0.1)
end

local function disconnectAction(instance)
	local function find(element)
		if element.props.name == "RojoDisconnect" then
			return element.props.onTriggered
		end
		for _, child in element.children do
			local callback = find(child)
			if callback then
				return callback
			end
		end
	end
	local callback = find(instance:render())
	assert(callback, "render must expose the Disconnect plugin action")
	callback()
end

-- A saved foreign endpoint cannot display a reminder after managed readiness.
reset()
settings.syncReminderMode = "Fullscreen"
local reminder = Promise.new()
local managed = Promise.new()
connectQueue = { reminder, managed }
local reminded = app()
world.ChildAdded:Fire(marker())
managed:resolve({ projectName = "Game@worktree", sessionId = "launch", rootInstanceId = "root" })
initialSync()
openStream()
reminder:resolve({ projectName = "Foreign", sessionId = "foreign" })
assert(#httpRequests == 1 and reminded.serveSession:getStatus() == Session.Status.Connected)
assert(
	reminded.dismissSyncReminder == nil,
	"stale reminder must not show a fullscreen Connect prompt after managed ready"
)
reminded:willUnmount()

-- A preexisting fullscreen reminder disappears as soon as a valid marker arrives.
reset()
settings.syncReminderMode = "Fullscreen"
local warned = app()
server("Foreign", "foreign")
assert(warned.dismissSyncReminder ~= nil and reads == 0, "no-marker reminders retain manual Connect")
apiConnect = Promise.new()
apiRead = Promise.new()
world.ChildAdded:Fire(marker())
assert(warned.dismissSyncReminder == nil, "marker arrival clears the old reminder before connection")
for _, notification in warned.state.notifications do
	assert(not notification.isFullscreen, "old fullscreen reminder is removed")
end
warned:willUnmount()

-- Late success/failure reminders cannot outlive disconnect, replacement, or unmount.
for _, when in { "disconnect", "unmount", "replacement" } do
	for _, outcome in { "success", "failure" } do
		reset()
		settings.syncReminderMode = "Fullscreen"
		settings.priorEndpoints["0"].timestamp = 60
		local staleReminder = Promise.new()
		connectQueue = { staleReminder }
		local instance = app()
		if when == "unmount" then
			instance:willUnmount()
		elseif when == "disconnect" then
			instance:endSession()
		else
			world.ChildAdded:Fire(marker())
		end
		if outcome == "success" then
			staleReminder:resolve({ projectName = "Foreign", sessionId = "foreign" })
		else
			staleReminder:reject("offline")
		end
		assert(instance.dismissSyncReminder == nil, "stale reminder callbacks cannot survive a generation change")
		if when ~= "unmount" then
			instance:willUnmount()
		end
	end
end

-- Managed downtime never probes a saved foreign endpoint for a reminder.
reset()
existing = marker()
local withoutReminder = app()
server()
initialSync()
stream:reject("offline")
settings.syncReminderMode = "Fullscreen"
local beforeReminder = connects
withoutReminder:checkSyncReminder()
assert(connects == beforeReminder and withoutReminder.dismissSyncReminder == nil)
withoutReminder:willUnmount()

-- No-marker failed lookup still offers the stock manual reminder.
reset()
settings.syncReminderMode = "Fullscreen"
settings.priorEndpoints["0"].timestamp = 60
local missing = app()
apiConnect:reject("offline")
assert(missing.dismissSyncReminder ~= nil and missing.serveSession == nil)
missing:willUnmount()

-- Existing-marker connection runs the real initial-sync and stream-readiness code.
reset()
existing = marker()
local first = app()
assert(existing.destroyed and connects == 1 and currentApi.__baseUrl == "http://localhost:34872")
server()
assert(reads == 1 and #httpRequests == 0)
initialSync()
assert(first.serveSession:getStatus() == Session.Status.Connected and #httpRequests == 0)
advance(1)
assert(#httpRequests == 0, "Connecting is not ready")
openStream()
assert(#httpRequests == 1 and httpRequests[1] == callbackUrl and world.Name == "Game@worktree")
advance(1)
assert(#httpRequests == 1, "acknowledge only once")
local duplicate = marker()
world.ChildAdded:Fire(duplicate)
assert(duplicate.destroyed and connects == 1, "an active session consumes duplicate markers")
first:willUnmount()
local unmounted = marker()
world.ChildAdded:Fire(unmounted)
assert(not unmounted.destroyed and connects == 1, "unmount disconnects the marker listener")

-- No marker bypasses saved-endpoint automatic reconnect despite its enabled setting.
reset()
local manual = app()
server("Foreign", "old")
advance(1)
assert(connects == 0 and reads == 0 and #httpRequests == 0)
local delayed = marker()
world.ChildAdded:Fire(delayed)
assert(delayed.destroyed and connects == 1)
assert(reads == 0 and manual.serveSession == nil, "stale persisted response must not sync")
manual:endSession()
assert(manual.forgeMarker == nil)

-- Manual Connect keeps stock project selection and sends no launch acknowledgement.
reset()
settings.confirmationBehavior = "Never"
local clicked = app()
clicked:startSession()
server("Manually chosen", "manual-session")
initialSync()
openStream()
assert(
	clicked.serveSession:getStatus() == Session.Status.Connected
		and world.Name == "Manually chosen"
		and #httpRequests == 0
)
clicked:endSession()

-- Playtest connections use the stock workspace endpoint without a launch marker.
reset()
edit = false
settings.autoConnectPlaytestServer = true
playtestUrl = "localhost:45678"
local playtest = app()
assert(connects == 1 and currentApi.__baseUrl == "http://localhost:45678")
server("Playtest", "playtest-session")
initialSync()
openStream()
assert(playtest.serveSession:getStatus() == Session.Status.Connected and #httpRequests == 0)
playtest:endSession()

for _, identity in { { "Foreign", "launch" }, { "Game@worktree", "foreign" } } do
	reset()
	emptyDiff = true
	local instance = app()
	world.ChildAdded:Fire(marker())
	server(identity[1], identity[2])
	advance(0.9)
	assert(reads == 0 and #httpRequests == 0 and instance.serveSession == nil, "reject identity before initial sync")
	instance:willUnmount()
end
for _, mode in { "throw", "reject" } do
	reset()
	local instance = app()
	world.ChildAdded:Fire(marker())
	server()
	initialSync()
	httpFailure = mode
	openStream()
	assert(
		instance.serveSession:getStatus() == Session.Status.Connected,
		"acknowledgement errors cannot stop synchronization"
	)
	instance:willUnmount()
end
for _, state in { "Error", "Closed" } do
	reset()
	local instance = app()
	world.ChildAdded:Fire(marker())
	server()
	initialSync()
	currentApi.__wsClient.ConnectionState = state
	advance(1)
	assert(#httpRequests == 0)
	instance:willUnmount()
end
for _, when in { "connect", "initial", "stream" } do
	reset()
	local instance = app()
	world.ChildAdded:Fire(marker())
	if when ~= "connect" then
		server()
	end
	if when == "stream" then
		initialSync()
	end
	instance:endSession()
	server()
	initialSync()
	advance(1)
	assert(instance.serveSession == nil and instance.forgeMarker == nil and #httpRequests == 0)
	instance:willUnmount()
end
reset()
local failed = app()
world.ChildAdded:Fire(marker())
server()
apiRead:reject("initial sync failed")
advance(0.9)
assert(failed.serveSession == nil and #httpRequests == 0)
failed:willUnmount()
reset()
local bounded = app()
world.ChildAdded:Fire(marker())
server()
initialSync()
advance(181)
openStream()
assert(#httpRequests == 0)
bounded:willUnmount()

for _, ignored in
	{
		marker(nil, true),
		marker(nil, false, "Folder"),
		marker({ Host = "foreign", Port = "1", SessionId = "s", ProjectName = "p" }),
		marker({ Host = "localhost", Port = 12, SessionId = "s", ProjectName = "p" }),
		marker({ Host = "localhost", Port = "99999", SessionId = "s", ProjectName = "p" }),
		marker({
			Host = "localhost",
			Port = "12",
			SessionId = "s",
			ProjectName = "p",
			ReadyUrl = "https://foreign/ack",
		}),
	}
do
	reset()
	local instance = app()
	world.ChildAdded:Fire(ignored)
	assert(ignored.destroyed and connects == 0)
	instance:willUnmount()
end
reset()
edit = false
local playing = app()
local ignored = marker()
world.ChildAdded:Fire(ignored)
assert(ignored.destroyed and connects == 0)
playing:willUnmount()
reset()
local currentUser = app()
local foreignUser = marker()
foreignUser.Name = "ROJO_OPEN_99"
world.ChildAdded:Fire(foreignUser)
assert(not foreignUser.destroyed and connects == 0)
currentUser:willUnmount()
print("PASS: full shipped App/ServeSession marker, identity, initial sync, stream, cancellation, and HTTP isolation")

-- A restarted server supplies a fresh identity and the current initial tree.
reset()
existing = marker()
local reconnecting = app()
server()
initialSync()
openStream()
stream:reject("server stopped")
assert(reconnecting.serveSession == nil and reconnecting.forgeMarker ~= nil, "automatic disconnect retains marker")
apiConnect = Promise.new()
apiRead = Promise.new()
advance(0.9)
assert(connects == 1, "retry waits one second")
advance(0.1)
assert(connects == 2, "retry polls the marker endpoint")
server("Game@worktree", "restarted")
initialSync("offline edit")
openStream()
assert(
	reconnecting.serveSession:getStatus() == Session.Status.Connected and reads == 2,
	"fresh identity performs initial sync"
)
assert(world.probe == "offline edit", "edits made while Rojo was down sync after restart")
assert(#httpRequests == 1, "reconnect does not repeat launch acknowledgement")
reconnecting:willUnmount()

-- A cancelled pending initial read cannot apply a stale tree.
reset()
existing = marker()
local cancelledRead = app()
server()
cancelledRead:endSession()
initialSync("cancelled")
assert(world.probe == "saved", "manual disconnect cancels initial synchronization")
cancelledRead:willUnmount()

-- Refuse each foreign server once, keep the fixed endpoint, and accept a later matching restart.
reset()
existing = marker()
local refusing = app()
server()
initialSync()
openStream()
stream:reject("offline")
refusing.setHost("foreign-ui")
refusing.setPort("12345")
local function refusalCount(instance)
	local count = 0
	for _, notification in instance.state.notifications do
		if notification.text:find("Refused Rojo project", 1, true) then
			count += 1
		end
	end
	return count
end
for index, identity in { "foreign-one", "foreign-one", "foreign-two" } do
	apiConnect = Promise.new()
	advance(1)
	server("Other@worktree", identity)
	assert(
		refusing.serveSession == nil and reads == 1 and world.probe == "initial",
		"foreign wrapper never applies data"
	)
	assert(refusalCount(refusing) == (if index == 3 then 2 else 1), "one notice per refused server identity")
end
apiConnect = Promise.new()
apiRead = Promise.new()
advance(1)
server("Game@worktree", "correct")
initialSync("new matching tree")
openStream()
assert(refusing.serveSession:getStatus() == Session.Status.Connected and world.probe == "new matching tree")
for _, url in apiUrls do
	assert(url == "http://localhost:34872", "UI edits do not retarget managed reconnect")
end
refusing:willUnmount()

-- Transient/protocol failures retry serially; repeated disconnect callbacks create no extra loop.
reset()
existing = marker()
local retrying = app()
server()
initialSync()
local oldSession = retrying.serveSession
stream:reject("socket error")
oldSession:stop()
oldSession:stop()
apiConnect = Promise.new()
advance(1)
local count = connects
advance(10)
assert(connects == count, "only one identity lookup in flight")
apiConnect:reject("protocol/request error")
apiConnect = Promise.new()
advance(0.9)
assert(connects == count)
advance(0.1)
apiConnect:reject("network offline")
apiConnect = Promise.new()
advance(1)
server("Game@worktree", "after-errors")
apiRead = Promise.new()
retrying:endSession()
advance(5)
assert(retrying.serveSession == nil and retrying.forgeMarker == nil and #httpRequests == 0)
retrying:willUnmount()

-- Disconnect during downtime or a pending lookup and unmount suppress late continuations.
for _, when in { "downtime", "lookup", "unmount" } do
	reset()
	existing = marker()
	local instance = app()
	server()
	initialSync()
	stream:reject("offline")
	apiConnect = Promise.new()
	apiRead = Promise.new()
	if when ~= "downtime" then
		advance(1)
	end
	if when == "unmount" then
		instance:willUnmount()
	else
		disconnectAction(instance)
	end
	local stoppedAt = connects
	server("Game@worktree", "late")
	initialSync("stale tree")
	advance(10)
	assert(
		connects == stoppedAt
			and instance.serveSession == nil
			and instance.forgeMarker == nil
			and world.probe == "initial",
		"manual cleanup suppresses late reconnect"
	)
	if when ~= "unmount" then
		instance:willUnmount()
	end
end

-- Poll/connection identity races are rejected before the read.
for _, identity in { { "Game@worktree", "changed" }, { "Other@worktree", "polled" } } do
	reset()
	existing = marker()
	local raced = app()
	server()
	initialSync()
	stream:reject("offline")
	local polled = Promise.new()
	local changed = Promise.new()
	connectQueue = { polled, changed }
	apiRead = Promise.new()
	advance(1)
	polled:resolve({ projectName = "Game@worktree", sessionId = "polled" })
	changed:resolve({ projectName = identity[1], sessionId = identity[2], rootInstanceId = "root" })
	assert(
		reads == 1 and raced.serveSession == nil and world.probe == "initial",
		"session validates both identities again after lookup"
	)
	raced:willUnmount()
end

-- The rendered Disconnect action cancels each stage of the fresh reconnect.
for _, when in { "connect", "initial", "stream" } do
	reset()
	existing = marker()
	local instance = app()
	server()
	initialSync()
	stream:reject("offline")
	local lookup = Promise.new()
	local handshake = Promise.new()
	connectQueue = { lookup, handshake }
	apiRead = Promise.new()
	advance(1)
	lookup:resolve({ projectName = "Game@worktree", sessionId = "fresh" })
	if when ~= "connect" then
		handshake:resolve({ projectName = "Game@worktree", sessionId = "fresh", rootInstanceId = "root" })
	end
	if when == "stream" then
		initialSync("fresh tree")
	end
	disconnectAction(instance)
	handshake:resolve({ projectName = "Game@worktree", sessionId = "fresh", rootInstanceId = "root" })
	initialSync("cancelled tree")
	advance(5)
	assert(instance.serveSession == nil and instance.forgeMarker == nil and #httpRequests == 0)
	assert(
		world.probe == (if when == "stream" then "fresh tree" else "initial"),
		"cancelled reconnect cannot apply a later tree"
	)
	instance:willUnmount()
end

-- A replacement marker cancels an old identity request, even while Studio is disconnected.
reset()
existing = marker()
local replaced = app()
server()
initialSync()
stream:reject("offline")
local stale = Promise.new()
apiConnect = stale
advance(1)
apiConnect = Promise.new()
apiRead = Promise.new()
world.ChildAdded:Fire(
	marker({ Host = "localhost", Port = "34567", SessionId = "replacement", ProjectName = "New@worktree" })
)
server("New@worktree", "replacement")
initialSync("replacement tree")
openStream()
local replacementCount = connects
stale:resolve({ projectName = "Other@worktree", sessionId = "stale" })
advance(5)
assert(
	connects == replacementCount
		and world.Name == "New@worktree"
		and world.probe == "replacement tree"
		and refusalCount(replaced) == 0
)
replaced:willUnmount()

-- A new marker also replaces a connection whose handshake or initial read is pending.
for _, when in { "connect", "initial" } do
	reset()
	existing = marker()
	local instance = app()
	local staleConnect = apiConnect
	local staleRead = apiRead
	if when == "initial" then
		server()
	end
	apiConnect = Promise.new()
	apiRead = Promise.new()
	world.ChildAdded:Fire(
		marker({ Host = "localhost", Port = "34567", SessionId = "replacement", ProjectName = "New@worktree" })
	)
	assert(connects == 2, "replacement marker cancels a pending connection and starts its own")
	server("New@worktree", "replacement")
	initialSync("replacement tree")
	openStream()
	staleConnect:resolve({ projectName = "Game@worktree", sessionId = "launch", rootInstanceId = "root" })
	staleRead:resolve({ messageCursor = 1, instances = { probe = "stale tree" } })
	advance(2)
	assert(
		world.Name == "New@worktree" and world.probe == "replacement tree" and #httpRequests == 0,
		"replacement marker cancels pending old synchronization"
	)
	instance:willUnmount()
end

-- Initial failure consumes the original one-shot readiness URL before any fresh session syncs.
for _, failure in { "connect", "initial", "stream" } do
	reset()
	existing = marker()
	local instance = app()
	if failure == "connect" then
		apiConnect:reject("initial connect failed")
	else
		server()
		if failure == "initial" then
			apiRead:reject("initial read failed")
		else
			initialSync()
			stream:reject("closed before Open")
		end
	end
	apiConnect = Promise.new()
	apiRead = Promise.new()
	advance(1)
	server("Game@worktree", "fresh-before-ack")
	initialSync("fresh tree")
	openStream()
	assert(
		instance.serveSession:getStatus() == Session.Status.Connected
			and world.probe == "fresh tree"
			and #httpRequests == 0,
		"fresh reconnect must never acknowledge the original launch token"
	)
	instance:willUnmount()
end
print("PASS: reconnect, offline edits, foreign identity, fixed endpoint, cancellation, and original readiness identity")

-- Bootstrap metadata is accepted only for the Rojo identity actually connected.
for _, outcome in { "valid", "delayed", "foreign-project", "foreign-session", "unreachable" } do
	reset()
	local isReady = outcome ~= "delayed"
	local attributes = {
		ProjectName = "Game@worktree",
		SessionId = "",
		CaptureUrl = "http://localhost:50002/capture/secret?projectName=Game&sessionId=",
	}
	local capture = {
		IsA = function(_, name)
			return name == "Configuration"
		end,
		GetAttribute = function(_, name)
			return attributes[name]
		end,
		SetAttribute = function(_, name, value)
			attributes[name] = value
		end,
	}
	services.ServerStorage.FindFirstChild = function()
		return capture
	end
	services.HttpService = {
		GetAsync = function(_, url)
			assert(string.find(url, "&identity=1", 1, true))
			if outcome == "unreachable" or not isReady then
				error("offline")
			end
			return "identity"
		end,
		JSONDecode = function()
			return {
				projectName = if outcome == "foreign-project" then "Foreign" else "Game@worktree",
				sessionId = if outcome == "foreign-session" then "stale" else "launch",
				url = "http://localhost:50002/capture/secret?projectName=Game&sessionId=launch",
			}
		end,
	}
	existing = marker()
	local instance = app()
	server()
	initialSync()
	if outcome == "delayed" then
		assert(attributes.SessionId == "", "bootstrap remains inert before binding")
		isReady = true
		advance(0.2)
	end
	if outcome == "valid" or outcome == "delayed" then
		assert(
			attributes.SessionId == "launch" and attributes.ConnectedSessionId == "launch",
			"publish only the verified connected identity"
		)
	else
		assert(
			attributes.SessionId == "" and attributes.ConnectedSessionId == nil,
			"foreign or unavailable bootstrap stays inert"
		)
	end
	instance:willUnmount()
end
print("PASS: capture bootstrap identity binding")

-- A held identity response cannot revive a disconnected or replaced marker.
for _, change in { "disconnect", "capture", "marker", "attributes" } do
	reset()
	local attributes = {
		ProjectName = "Game@worktree",
		SessionId = "",
		CaptureUrl = "http://localhost:50002/capture/secret?projectName=Game&sessionId=",
	}
	local capture = {
		IsA = function(_, name)
			return name == "Configuration"
		end,
		GetAttribute = function(_, name)
			return attributes[name]
		end,
		SetAttribute = function(_, name, value)
			attributes[name] = value
		end,
	}
	local currentCapture = capture
	services.ServerStorage.FindFirstChild = function()
		return currentCapture
	end
	services.HttpService = {
		GetAsync = function()
			tasks.wait(1)
			return "identity"
		end,
		JSONDecode = function()
			return {
				projectName = "Game@worktree",
				sessionId = "launch",
				url = "http://localhost:50002/capture/secret?projectName=Game&sessionId=launch",
			}
		end,
	}
	existing = marker()
	local instance = app()
	server()
	local originalApi = currentApi
	tasks.spawn(initialSync)
	assert(attributes.SessionId == "", "the held identity response has not published")
	if change == "disconnect" then
		disconnectAction(instance)
	elseif change == "capture" then
		currentCapture = nil
	elseif change == "marker" then
		world.ChildAdded:Fire(marker({ SessionId = "replacement" }))
	else
		attributes.ProjectName = "Replacement"
	end
	advance(1)
	assert(
		attributes.SessionId == "" and attributes.ConnectedSessionId == nil,
		"a stale bootstrap response must not publish after " .. change
	)
	if change == "disconnect" or change == "marker" then
		assert(originalApi.__wsClient == nil, "a cancelled bootstrap must not reopen the transport")
	end
	instance:willUnmount()
end
print("PASS: held capture bootstrap cancellation and replacement")

-- Publishing to another place ends the session for good: a reconnect would set the project's ids again.
if idSignals.PlaceId ~= nil then
	services.ServerStorage.FindFirstChild = function()
		return nil
	end
	for _, property in { "PlaceId", "GameId" } do
		for _, isExpected in { true, false } do
			reset()
			existing = marker()
			local instance = app()
			server()
			initialSync()
			openStream()
			world[property] = 7
			serverInfo = if property == "PlaceId"
				then { placeId = if isExpected then 7 else 1 }
				else { gameId = if isExpected then 7 else 1 }
			idSignals[property]:Fire()
			local count = connects
			advance(5)
			assert(connects == count, "a place change never reconnects by itself")
			assert(
				(instance.serveSession ~= nil) == isExpected and (instance.forgeMarker ~= nil) == isExpected,
				"only an id that differs from the project's ends the session"
			)
			world[property] = 0
			instance:willUnmount()
		end
	end

	-- A place the project doesn't serve keeps its marker: Rojo refuses the connection itself.
	reset()
	existing = marker()
	local instance = app()
	server()
	initialSync()
	world.PlaceId = 7
	serverInfo = { expectedPlaceIds = { 1 } }
	idSignals.PlaceId:Fire()
	assert(instance.serveSession == nil and instance.forgeMarker ~= nil)
	world.PlaceId = 0
	serverInfo = {}
	instance:willUnmount()
	print("PASS: place change")
end
