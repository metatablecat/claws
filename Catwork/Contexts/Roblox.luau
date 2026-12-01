-- A lot of this module is just logic out of Catwork
-- but moved here to allow for shared loading
const RunService = game:GetService("RunService")
const Plugin = script:FindFirstAncestorOfClass("Plugin")

const LOADMODE_SERVICES = 1
const LOADMODE_SHARED = 2
const LOADMODE_BOTH = 3

const SERVICE_QUERY = ">#catwork>#AppPackages>Instance>#Services>Instance"
const SHARED_QUERY = ">#catwork>#AppPackages>Instance>#SharedServices>Instance"
const PLUGIN_QUERY = ">#AppPackages>Instance>#Services>Instance"

-- update this type as needed
type Catwork = {
	__CATWORK_INTERNAL_INIT_VARCONTEXT: (
		modules: {[string]: any},
		defer: typeof(task.defer),
		...any
	) -> ()
}

const function loadUserModule(module: ModuleScript): (boolean, {[string]: unknown})
	local ok, export: {[string]: any} = coroutine.resume(coroutine.create(require), module)
	if not ok then
		warn(`Module {module} experienced error while loading.`)
		return false, nil
	end
	
	if not export then
		warn(`{module} cannot yield on require.`)
		return false, nil
	end
	
	if type(export) ~= "table" or not table.isfrozen(export) then
		warn(`Module {module} appears to not be using the Luau export system`)
		return false, nil
	end
	
	return true, export
end

const function loadModules(modules): {[ModuleScript]: {[string]: unknown}}
	const loaded = {}
	for _, module in modules do
		const ok, export = loadUserModule(module)
		if not ok then continue end
		loaded[module] = export
	end
	return loaded
end

const function shallowGetModules(root: Instance, query: string, push: {ModuleScript})
	for _, module in root:QueryDescendants(query) do
		if module:IsA("ModuleScript") then
			table.insert(push, module)
		else
			for _, module in module:QueryDescendants(">ModuleScript") do
				table.insert(push, module)
			end
		end
	end
end

const function stageChunk(
	rootService: Instance,
	loadMode: number,
	stage: {ModuleScript}
)
	if loadMode % 1 ~= 0 then shallowGetModules(rootService, SERVICE_QUERY, stage) end
	if loadMode > 1 then shallowGetModules(rootService, SHARED_QUERY, stage) end
end

const function commonPreInit(coreRoot: Instance?): Catwork
	if not coreRoot then error("No 'catwork' coreroot") end
	const CatworkModule = coreRoot:FindFirstChild("Catwork")
	if not CatworkModule then error("No Catwork module in core folder") end
	const Interfaces =  coreRoot:FindFirstChild("Interfaces")

	const Catwork:Catwork = require(CatworkModule)
	if Interfaces then
		for _, interface in Interfaces:QueryDescendants(">ModuleScript") do require(interface) end
	end

	return Catwork
end

const function loadGameContext(isServer: boolean)
	const ReplicatedStorage = game:GetService("ReplicatedStorage")
	const ReplicatedFirst = game:GetService("ReplicatedFirst")
	const Catwork = commonPreInit(ReplicatedFirst:FindFirstChild("catwork"))

	if isServer then
		const stage = {}
		stageChunk(game:GetService("ServerScriptService"), LOADMODE_SERVICES, {})
		stageChunk(ReplicatedStorage, LOADMODE_SHARED, {})

		Catwork.__CATWORK_INTERNAL_INIT_VARCONTEXT(loadModules(stage), task.defer)
	else
		const LocalPlayer = game:GetService("Players").LocalPlayer

		-- we cant stage here as much as we'd love to
		const stage1, stage2 = {}, {}
		stageChunk(ReplicatedFirst, LOADMODE_SERVICES, stage1)
		Catwork.__CATWORK_INTERNAL_INIT_VARCONTEXT(loadModules(stage1), task.defer, LocalPlayer)

		if not game:IsLoaded() then game.Loaded:Wait() end
		stageChunk(ReplicatedStorage, LOADMODE_BOTH, stage2)
		Catwork.__CATWORK_INTERNAL_INIT_VARCONTEXT(loadModules(stage2), task.defer, LocalPlayer)
	end
end

const function loadPluginContext()
	-- we'll use a similar staging strategy here though our query will be simpler
	const Catwork:Catwork = commonPreInit(script.Parent)
	const stage = {}
	shallowGetModules(script.Parent, PLUGIN_QUERY, stage)
	Catwork.__CATWORK_INTERNAL_INIT_VARCONTEXT(loadModules(stage), task.defer)
end

export function loadSelf()
	if Plugin then
		loadPluginContext()
	else
		loadGameContext(RunService:IsServer())
	end
end