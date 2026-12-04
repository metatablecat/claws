--[[
CATWORK LAUNCHER
VERSION 2.0.0

metatablecatgames 2024, 2026-

LICENSED UNDER AN APACHE 2.0 LICENSE
--]]
--!strict

const BoundObjects: {[ObjectHandle<unknown>]: InitFn<unknown>} = {}
const InitContextPostInits: {
	untagged: {(string) -> ()},
	[string]: {(string) -> ()}
} = {untagged = {}}
const HandleState: setmetatable<{[ObjectHandle<unknown>]: {
	captured: unknown,
	waiting: {thread}
}}, {__mode: "k"}> = setmetatable({}, {__mode = "k"})
const ObjectHandle = {}; ObjectHandle.__index = ObjectHandle

type AsyncHandleFunc = <T...>(fnOrThread: (T...) -> ()|thread, T...) -> thread
type ExportModule = typeof(table.freeze({}::{[string]:any}))

type InitFn<T> = (
	module: ExportModule,
	sethandle: (T) -> (),
	...unknown
) -> ()

export type ObjectHandle<T> = {
	read Get: (ObjectHandle<T>) -> T,
	read Wait: (ObjectHandle<T>) -> T
}

const function objectResolver<T>(linker: ObjectHandle<T>, defer: AsyncHandleFunc): (T) -> ()
	const capture = HandleState[linker]
	return function(T)
		const oldCapture = capture.captured
		capture.captured = T
		if oldCapture then return end
		
		for _, thread in capture.waiting do
			defer(thread, T)
		end
		capture.waiting = {}
	end
end

const function loadModuleState(
	export: ExportModule,
	defer: AsyncHandleFunc,
	...
)
	for symbol, linker in export do
		const linkfn = BoundObjects[linker]
		if linkfn then
			BoundObjects[linker] = nil
			defer(linkfn, export, objectResolver(linker, defer), ...)
		end
	end
end

@deprecated export function __CATWORK_INTERNAL_INIT(...)
	error("Please upgrade to __CATWORK_INTERNAL_INIT_VARCONTEXT")
end

export function __CATWORK_INTERNAL_INIT_VARCONTEXT(
	modules: {ExportModule},
	defer: AsyncHandleFunc,
	loadContextKey: string,
	...
)
	assert(loadContextKey ~= "untagged", "'untagged' is used for global init events and cannot be used")

	for _, export in modules do loadModuleState(export, defer, ...) end
	const slot = InitContextPostInits[loadContextKey]
	if slot then
		for _, fn in slot do defer(fn, loadContextKey) end
	end
	for _, fn in InitContextPostInits.untagged do defer(fn, loadContextKey) end
end

const function newObjectHandle<T>(object): ObjectHandle<T>
	const handle: ObjectHandle<T> = setmetatable({}, ObjectHandle)
	table.freeze(handle)
	
	HandleState[handle] = {
		captured = nil,
		waiting = {}
	}
	
	return handle
end

function ObjectHandle.Wait<T>(self: ObjectHandle<T>): T
	local captureInfo = HandleState[self]
	if not captureInfo.captured then
		local thread = coroutine.running()
		table.insert(captureInfo.waiting, thread)
		return coroutine.yield()
	end
	return captureInfo.captured :: T
end

function ObjectHandle.Get<T>(self: ObjectHandle<T>): T
	return HandleState[self].captured :: T
end

export function RegisterInterfaceBinding<U, T...>(
	fn: (T...) -> (InitFn<U>)
): (T...) -> ObjectHandle<U>
	return function(...)
		const ifn = fn(...)
		const handle = newObjectHandle<<U>>()
		BoundObjects[handle] = ifn
		return handle
	end
end

export function RegisterContextKeyPostInit(key: string, postInit: (key: string) -> ())
	local slot = InitContextPostInits[key]
	if not slot then
		slot = {}
		InitContextPostInits[key] = slot
	end
	table.insert(slot, postInit)
end

export function RegisterGlobalPostInit(postInit: (key: string) -> ())
	table.insert(InitContextPostInits.untagged, postInit)
end

export const Service = RegisterInterfaceBinding<<boolean>>(function(serviceFn: (...unknown) -> ())
	assert(type(serviceFn) == "function", "serviceFn must be a function")
	return function(module: ExportModule, objectResolve: (boolean) -> (), ...)
		serviceFn(...)
		objectResolve(true)
	end
end)