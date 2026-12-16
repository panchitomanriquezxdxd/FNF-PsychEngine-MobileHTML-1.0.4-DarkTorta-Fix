package backend.threads;

/**
 * Minimal `sys.thread.Thread` stand-in for single-threaded targets.
 * `create` runs the function once on the next timer tick instead of in parallel.
 */
class Thread
{
	public static function create(callb:Void->Void):Thread
	{
		haxe.Timer.delay(callb, 0);
		return new Thread();
	}

	function new() {}
}
