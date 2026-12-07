-- Handles API, slightly different way of attacking this thats much simpler

type ClawInterface<U, A...> = {
	HandleAdded: (Claw<U>, (U) -> (), A...) -> ()
} & ({
	CanDestroy: false
} | {
	HandleDestroyed: (Claw<U>, U?) -> ()?,
	CanDestroy: true
})

type ClawState<U, A...> = {
	handle: Claw<U>,
	interface: ClawInterface<U, A...>,

	capture: U?,
	waiting: {thread},
}

type InternalClawState = ClawState<unknown> & {
	initRunFn: (Claw<unknown>, ...unknown) -> ()
}

const ClawInterfaceRefs: {
	[Claw<unknown>]: ClawState<unknown, ...unknown>
} = {}
const ServiceClaws: {
	[Claw<boolean>]: InternalClawState
} = {}

export type Claw<U> = {
	read Get: (Claw<U>) -> U?,
	read Wait: (Claw<U>) -> U,
	read Destroy: (Claw<U>) -> (),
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
	if state.interface.CanDestroy == false then error("Cant destroy this claw") end
	ClawInterfaceRefs[self] = nil

	const destroyFn = state.interface.HandleDestroyed
	if destroyFn then task.defer(destroyFn, self, state.capture) end
end

function Claw.IsDestroyed<U>(self: Claw<U>): boolean
	return ClawInterfaceRefs[self] == nil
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

const function releaseClaw<U>(claw: Claw<U>, provider: ClawState<U, ...unknown>|InternalClawState, ...)
	const resolver = getClawResolver(provider)
	if provider.initRunFn then
		provider.initRunFn(claw, ...)
		resolver(true)
	else
		provider.interface.HandleAdded(claw, resolver, ...)
	end
end

export function CreateClawInterface<U, A...>(
	InterfaceFunctions: ClawInterface<U, A...>
): (A...) -> Claw<U>
	return function(...: A...)
		const handle = newClaw<<U>>()
		const provider = {
			handle = handle,
			interface = InterfaceFunctions,
			waiting = {}
		}
		ClawInterfaceRefs[handle] = provider
		task.defer(releaseClaw, handle, provider, ...)
		return handle
	end
end

const INIT_SERVICE_TEMPLATE = {
	CanDestroy = false
}
export function InitClaw(initFn: (Claw<boolean>, ...unknown) -> ()): Claw<boolean>
	const handle = newClaw<<boolean>>()
	const interface = {
		handle = handle,
		interface = INIT_SERVICE_TEMPLATE,
		waiting = {},
		initRunFn = initFn
	}

	ServiceClaws[handle] = interface
	ClawInterfaceRefs[handle] = interface

	return handle
end

export function INTERNAL_loadInitClawsFor(
	moduleExports,
	...
)
	for _, module in moduleExports do
		const obj = module.Service
		const linkstate = obj and ServiceClaws[obj]
		if linkstate then task.defer(releaseClaw, obj, linkstate, ...) end
	end
end