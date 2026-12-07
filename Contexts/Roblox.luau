-- A lot of this module is just logic out of Catwork
-- but moved here to allow for shared loading

const RunService = game:GetService("RunService")
const Plugin = script:FindFirstAncestorOfClass("Plugin")

const LOADMODE_SERVICES = 1
const LOADMODE_SHARED = 2
const LOADMODE_BOTH = 3
const SERVICE_QUERY = ">#AppPackages>Instance>#Services>Instance"
const SHARED_QUERY = ">#AppPackages>Instance>#SharedServices>Instance"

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
	if loadMode % 2 == 1 then shallowGetModules(rootService, SERVICE_QUERY, stage) end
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
		stageChunk(game:GetService("ServerScriptService"), LOADMODE_SERVICES, stage)
		stageChunk(ReplicatedStorage, LOADMODE_SHARED, stage)
		stageChunk(ReplicatedFirst, LOADMODE_SHARED, stage)

		Catwork.__CATWORK_INTERNAL_INIT_VARCONTEXT(loadModules(stage), task.defer, "server")
	else
		const LocalPlayer = game:GetService("Players").LocalPlayer

		-- we cant stage here as much as we'd love to
		const stage1, stage2 = {}, {}
		stageChunk(ReplicatedFirst, LOADMODE_BOTH, stage1)
		Catwork.__CATWORK_INTERNAL_INIT_VARCONTEXT(loadModules(stage1), task.defer, "sharedfirst", LocalPlayer)

		if not game:IsLoaded() then game.Loaded:Wait() end
		stageChunk(ReplicatedStorage, LOADMODE_BOTH, stage2)
		Catwork.__CATWORK_INTERNAL_INIT_VARCONTEXT(loadModules(stage2), task.defer, "shared", LocalPlayer)
	end
end

const function loadPluginContext()
	-- we'll use a similar staging strategy here though our query will be simpler
	const Catwork:Catwork = commonPreInit(script.Parent)
	const stage = {}
	shallowGetModules(script.Parent.Parent, SERVICE_QUERY, stage)
	Catwork.__CATWORK_INTERNAL_INIT_VARCONTEXT(loadModules(stage), task.defer, "plugin")
end

export function loadSelf()
	if Plugin then
		loadPluginContext()
	else
		loadGameContext(RunService:IsServer())
	end
end

type PackageContext = {
	Name: string,
	Instance: Instance,
	Context: "SharedFirst" | "Shared" | "Server",
	
	ConsumerCounters: {
		SharedFirst: number,
		Shared: number,
		Server: number,
	},
	
	ContainsServices: false,
	References: {[ObjectValue]: PackageContext}
}

export function deployPack(package)
	const ReplicatedFirst = game:GetService("ReplicatedFirst")
	const ReplicatedStorage = game:GetService("ReplicatedStorage")
	const ServerScriptService = game:GetService("ServerScriptService")
	const contexts: {[Instance]: PackageContext} = {}

	if package.Parent ~= ServerScriptService then
		warn("Package is not parented to ServerScriptService. This may cause issues with code security.")
	end

	const CatworkFolder = package.catwork
	const launcher = CatworkFolder.Catwork

	CatworkFolder.Parent = ReplicatedFirst
	const AppPackages = package.AppPackages

	const function makeContext(folder: Instance, forceContext: string?)
		return {
			Name = folder.Parent.Name,
			Instance = folder,
			Context = forceContext or folder.Name,
			ConsumerCounters = {
				SharedFirst = 0,
				Shared = 0,
				Server = 0,
			},
			ContainsServices = folder:FindFirstChild("Services") ~= nil,
			References = {}
		}
	end

	for _, contextFolder in AppPackages:QueryDescendants(">Instance>#Server, >Instance>#Shared, >Instance>#SharedFirst") do
		contexts[contextFolder] = makeContext(contextFolder)
	end

	const function findContext(obj): PackageContext?
		local la1, la2

		while true do
			la1 = obj and obj.Parent
			la2 = la1 and la1.Parent
			if not (obj or la1 or la2) then return nil end
			if la2 == AppPackages then return contexts[obj] end
			obj = obj.Parent
		end
	end

	const function INVALID_SERVERCLIENT_LINK(ref: PackageContext, context: PackageContext, ov: ObjectValue)
		warn(`Reference {ov:GetFullName()} is trying to link {context.Context} package {context.Name} to Server package {ref.Name}, which would be inaccessible to client code.`)
	end

	for folder, context in contexts do
		for _, refov in context.Instance:QueryDescendants(">#References>ObjectValue") do
			const refi = refov.Value
			if not refi then continue end
			if refi == launcher then continue end
			
			const refcontext = findContext(refi)
			if not refcontext then continue end
			
			if refcontext.Context == "Server" and context.Context ~= "Server" then
				INVALID_SERVERCLIENT_LINK(refcontext, context, refov)
				continue
			end
			
			context.References[refov] = refcontext
			refcontext.ConsumerCounters[context.Context] += 1
		end
	end

	const serverStoragePackages = {}
	const replicatedStoragePackages = {}
	const replicatedFirstPackages = {}

	for _, context in contexts do
		if context.Context == "Server" then
			-- can only be linked to by other server obejects
			assert(context.ConsumerCounters.SharedFirst == 0, "Server packages cannot have SharedFirst consumers")
			assert(context.ConsumerCounters.Shared == 0, "Server packages cannot have Shared consumers")
			
			table.insert(serverStoragePackages, context)
		else
			if context.ConsumerCounters.SharedFirst > 0 then
				table.insert(replicatedFirstPackages, context)
			else
				table.insert(if context.Context == "SharedFirst" then replicatedFirstPackages else replicatedStoragePackages, context)
			end
		end
	end

	-- New logic: we now parent deployments to a structure to better isolate Catwork from noise
	const function deploy(parent, deployment)
		const packages = Instance.new("Folder")
		packages.Name = "AppPackages"
		
		for _, context in deployment do
			const i = context.Instance
			i.Name = context.Name
			i.Parent = packages
		end

		packages.Parent = parent
	end

	deploy(ServerScriptService, serverStoragePackages)
	deploy(ReplicatedStorage, replicatedStoragePackages)
	deploy(ReplicatedFirst, replicatedFirstPackages)
	
	const interfaces = package:FindFirstChild("Interfaces")
	if interfaces then
		warn("Interfaces at the root of packages is legacy behaviour and will be unsupported soon")
		interfaces.Parent = CatworkFolder
	end
	
	CatworkFolder.Parent = ReplicatedFirst
	for _, scriptobj in CatworkFolder:QueryDescendants("BaseScript") do
		scriptobj.Enabled = true
	end

	package:Destroy()
end