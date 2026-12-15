package android.boost;

import facade.DBFacade as GameFacade;

/**
 * Stand-in for the PC mod API's Context, so Game Booster's FPS parts run here unchanged:
 * ctx.core.facade, ctx.state.floor and ctx.log.
 */
class Context {
	public var core:Core;
	public var state:State;

	public function new(facade:GameFacade) {
		core = new Core(facade);
		state = new State(facade);
	}

	public function log(message:String):Void {
		brain.logger.Logger.info("boost: " + message);
	}
}

class Core {
	public var facade:GameFacade;

	public function new(facade:GameFacade) {
		this.facade = facade;
	}
}

class State {
	public var floor(get, never):Dynamic;
	public var inTown(get, never):Bool;

	var facade:GameFacade;

	public function new(facade:GameFacade) {
		this.facade = facade;
	}

	function get_inTown():Bool {
		var db = facade;
		return db != null && db.mainStateMachine != null && db.mainStateMachine.currentStateName == "TownState";
	}

	function get_floor():Dynamic {
		return distributedObjects.DistributedDungeonFloor.current;
	}
}
