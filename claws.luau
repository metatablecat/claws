type Resolver<U> = (U?) -> ()

type ClawInterface<U, A...> = {
	HandleAdded: (Claw<U>, Resolver<U>, A...) -> (),
} & ({
	CanDestroy: true,
	HandleDestroyed: (Claw<U>, U?) -> ()?
} | {
	CanDestroy: false
})

type IClawState<U> = {
	handle: Claw<U>,
	resolved: boolean,
	canDestroy: boolean,
	capture: U?,
	waiting: {thread}
}

type VirtualClawState<U> = IClawState<U> & {
	__tag: "virtual"
}
type InterfaceClawState<U, A...> = IClawState<U> & {
	__tag: "interface",
	interface: ClawInterface<U, A...>,
}
type ClawState<U, A...> = VirtualClawState<U> | InterfaceClawState<U, A...>

const ClawInterfaceRefs: setmetatable<{
	[Claw<unknown>]: ClawState<unknown, ...unknown>
}, {__mode: "k"}> = setmetatable({}, {__mode = "k"})

export type Claw<U> = {
	read Tag: string,
	read Get: (Claw<U>) -> U?,
	read Wait: (Claw<U>) -> U,
	read Destroy: (Claw<U>) -> (),
	read IsDestroyed: (Claw<U>) -> boolean,
	read CanDestroy: (Claw<U>) -> boolean
}

const Claw = {}
Claw.__index = Claw

const function newClaw<U>(tag: string): Claw<U>
	const claw = setmetatable({Tag = tag}, Claw)
	table.freeze(claw)
	return claw
end

const function getClawState<U>(claw: U): ClawState<U, ...unknown>
	return ClawInterfaceRefs[claw] or error(`{claw} is destroyed or invalid`)
end

function Claw.Get<U>(self: Claw<U>): U?
	return getClawState(self).capture
end

function Claw.Wait<U>(self: Claw<U>): U
	const state = getClawState(self)

	if not state.resolved then
		const co = coroutine.running()
		table.insert(state.waiting, co)
		repeat
			coroutine.yield()
		until state.resolved
	end
	return state.capture
end

function Claw.Destroy<U>(self: Claw<U>)
	const state = ClawInterfaceRefs[self]
	if not state then return end
	ClawInterfaceRefs[self] = nil

	if not state.canDestroy then
		error(`{self} cannot be destroyed`)
	end

	if not state.resolved then
		warn(`{self} was destroyed before it could resolve`)
		state.resolved = true
		for _, v in state.waiting do
			task.defer(v)
		end
		state.waiting = {}
	end

	if state.__tag == "interface" then
		const destroyFn = state.interface.HandleDestroyed
		if destroyFn then task.defer(destroyFn, self, state.capture) end
	end
end

function Claw.IsDestroyed<U>(self: Claw<U>): boolean
	return ClawInterfaceRefs[self] == nil
end

function Claw.CanDestroy<U>(self: Claw<U>): boolean
	const state = ClawInterfaceRefs[self]
	return not state or state.canDestroy
end	

function Claw.__tostring<U>(self: Claw<U>): string
	return `Claw<{self.Tag}>`
end

const function getClawResolver<U>(claw: ClawState<U, ...unknown>): Resolver<U>
	return function(U)
		-- check the claw isn't destroyed
		if ClawInterfaceRefs[claw.handle] ~= claw then return end
		if claw.resolved then return end
		claw.resolved = true
		claw.capture = U

		for _, thread in claw.waiting do
			task.defer(thread)
		end

		claw.waiting = {}
	end
end

const function interfaceRunClawFn<U>(fn: (Resolver<U>, Claw<U>) -> (), claw: Claw<U>, resolver: Resolver<U>)
	const state = ClawInterfaceRefs[claw]
	if not state then return end
	fn(resolver, claw)

	if not state.resolved then
		if ClawInterfaceRefs[claw] then
			warn(`{claw} never resolves a value`)
			resolver()
		end
	end
end

export function createClawInterface<U, A...>(
	name: string,
	InterfaceFunctions: ClawInterface<U, A...>
): (A...) -> Claw<U>
	return function(...: A...)
		if string.byte(name, 1, 1) == 64 then error("interface names cannot start with @") end

		const handle = newClaw<<U>>(name)
		const provider = {
			__tag = "interface",
			resolved = false,
			handle = handle,
			canDestroy = (InterfaceFunctions.CanDestroy or InterfaceFunctions.HandleRemoved) and true,
			interface = InterfaceFunctions,
			waiting = {}
		}
		ClawInterfaceRefs[handle] = provider
		task.defer(interfaceRunClawFn, InterfaceFunctions.HandleAdded, handle, getClawResolver(handle))
		return handle
	end
end

export function create<T>(canDestroy: boolean?): (Claw<T>, (T) -> ())
	const claw = newClaw<<T>>("@virtual")
	-- this uses virtual state
	-- so we dont need to define extra logic here

	const interface = {
		__tag = "virtual",
		resolved = false,
		canDestroy = canDestroy and true,
		handle = claw,
		waiting = {}
	}
	ClawInterfaceRefs[claw] = interface
	return claw, getClawResolver(interface)
end

export function wrap<T>(fn: ((T) -> (), Claw<T>) -> (), canDestroy: boolean?): Claw<T>
	const claw, resolver = create<<T>>(canDestroy or false)
	task.defer(interfaceRunClawFn, fn, claw, resolver)
	return claw
end