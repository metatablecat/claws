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
	read Tag: string,
	read Get: (Claw<U>) -> U?,
	read Wait: (Claw<U>) -> U,
	read Destroy: (Claw<U>) -> (),
	read CanDestroy: (Claw<U>) -> boolean,
	read IsDestroyed: (Claw<U>) -> boolean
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

	if state.__tag == "interface" and state.interface.CanDestroy then error(`Cant destroy {self}`) end
	ClawInterfaceRefs[self] = nil

	if not state.capture then warn(`{self} was destroyed before it could resolve`) end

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

function Claw.__tostring<U>(self: Claw<U>): string
	return `Claw<{self.Tag}>`
end

const function getClawResolver<U>(claw: ClawState<U, ...unknown>): (U) -> ()
	return function(U)
		-- check the claw isn't destroyed
		if ClawInterfaceRefs[claw.handle] ~= claw then return end
		if claw.capture then return end
		claw.capture = U

		for _, thread in claw.waiting do
			task.defer(thread)
		end

		claw.waiting = {}
	end
end

const function interfaceRunClawFn<U>(fn: ((U) -> (), Claw<U>) -> (), claw: Claw<U>, resolver: (U) -> ())
	const state = ClawInterfaceRefs[claw]
	if not state then return end
	fn(resolver, claw)

	if not state.capture then
		if ClawInterfaceRefs[claw] then
			warn(`{claw} never resolves a value`)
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
			handle = handle,
			interface = InterfaceFunctions,
			waiting = {}
		}
		ClawInterfaceRefs[handle] = provider
		task.defer(interfaceRunClawFn, InterfaceFunctions.HandleAdded, handle, provider)
		return handle
	end
end

export function create<T>(): (Claw<T>, (T) -> ())
	const claw = newClaw<<T>>("@virtual")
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
	task.defer(interfaceRunClawFn, fn, claw, resolver)
	return claw
end