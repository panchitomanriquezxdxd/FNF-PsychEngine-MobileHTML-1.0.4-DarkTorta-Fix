package backend.threads;

/**
 * Stand-in for `sys.thread.FixedThreadPool` on targets without real threads (HTML5/JS).
 * Tasks are queued and run one per timer tick on the main thread, so the loading screen
 * can keep redrawing between tasks.
 */
class FixedThreadPool
{
	public var threadsCount(default, null):Int;

	var queue:Array<Void->Void> = [];
	var running:Bool = false;
	var stopped:Bool = false;

	public function new(threadsCount:Int)
	{
		this.threadsCount = threadsCount;
	}

	public function run(task:Void->Void):Void
	{
		if (stopped) throw "Task is rejected: the pool is shut down";
		queue.push(task);
		if (!running)
		{
			running = true;
			haxe.Timer.delay(tick, 0);
		}
	}

	public function shutdown():Void
	{
		stopped = true;
		queue = [];
	}

	function tick():Void
	{
		var task = queue.shift();
		if (task != null)
		{
			try task() catch (e:Dynamic) trace('Thread pool task failed: $e');
		}

		if (queue.length > 0)
			haxe.Timer.delay(tick, 0);
		else
			running = false;
	}
}
