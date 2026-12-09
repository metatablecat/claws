-- Handles API, slightly different way of attacking this thats much simpler

type ClawInterface<U, A...> = {
	HandleAdded: (Claw<U>, (U) -> (), A...) -> ()
} & ({
	CanDestroy: false
} | {
	HandleDestroyed: (Claw<U>, U?) -> ()?,
	CanDestroy: true
})

type IClawState<U> = {
	handle: Claw<U>,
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

const ClawInterfaceRefs: {
	[Claw<unknown>]: ClawState<unknown, ...unknown>
} = {}

export type Claw<U> = {
	read Get: (Claw<U>) -> U?,
	read Wait: (Claw<U>) -> U,
	read Destroy: (Claw<U>) -> (),
	read CanDestroy: (Claw<U>) -> boolean,
	read IsDestroyed: (Claw<U>) -> boolean
}

const Claw = {}
Claw.__index = Claw

const function newClaw<U>(): Claw<U>
	const claw = setmetatable({}, Claw)
	table.freeze(claw)
	return claw
end

const function getClawState<U>(claw: U): ClawState<U, ...unknown>
	return ClawInterfaceRefs[claw] or error("Trying to use a destroyed or invalid claw")
end

function Claw.Get<U>(self: Claw<U>): U?
	return getClawState(self).capture
end

function Claw.Wait<U>(self: Claw<U>): U
	const state = getClawState(self)
	local cap = state.capture

	if not cap then
		const co = coroutine.running()
		table.insert(state.waiting, co)
		repeat
			coroutine.yield()
			cap = state.capture
		until cap
	end
	return cap
end

function Claw.Destroy<U>(self: Claw<U>)
	const state = ClawInterfaceRefs[self]
	if not state then return end

	if state.__tag == "interface" and state.interface.CanDestroy then error("Cant destroy this claw") end
	ClawInterfaceRefs[self] = nil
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
	return not state
	or (state.__tag == "interface" and state.interface.CanDestroy)
	or state.__tag == "virtual"
end

const function getClawResolver<U>(claw: ClawState<U, ...unknown>): (U) -> ()
	return function(U)
		if claw.capture then return end
		claw.capture = U

		for _, thread in claw.waiting do
			task.defer(thread)
		end

		claw.waiting = {}
	end
end

const function releaseClaw<U>(claw: Claw<U>, provider: ClawState<U, ...unknown>, ...)
	const resolver = getClawResolver(provider)
	if provider.__tag ~= "interface" then error("invalid claw passed") end
	provider.interface.HandleAdded(claw, resolver, ...)
end

export function createClawInterface<U, A...>(
	InterfaceFunctions: ClawInterface<U, A...>
): (A...) -> Claw<U>
	return function(...: A...)
		const handle = newClaw<<U>>()
		const provider = {
			__tag = "interface",
			handle = handle,
			interface = InterfaceFunctions,
			waiting = {}
		}
		ClawInterfaceRefs[handle] = provider
		task.defer(releaseClaw, handle, provider, ...)
		return handle
	end
end

export function create<T>(): (Claw<T>, (T) -> ())
	const claw = newClaw<<T>>()
	-- this uses virtual state
	-- so we dont need to define extra logic here

	const interface = {
		__tag = "virtual",
		handle = claw,
		waiting = {}
	}
	ClawInterfaceRefs[claw] = interface
	return claw, getClawResolver(interface)
end

export function wrap<T>(fn: ((T) -> (), Claw<T>) -> ()): Claw<T>
	const claw, resolver = create<<T>>()
	task.defer(fn, claw, resolver)
	return claw
end