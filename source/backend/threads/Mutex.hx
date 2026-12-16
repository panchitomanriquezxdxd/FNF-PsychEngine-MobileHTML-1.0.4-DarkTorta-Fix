package backend.threads;

/** No-op `sys.thread.Mutex` for single-threaded targets. */
class Mutex
{
	public function new() {}
	public inline function acquire():Void {}
	public inline function tryAcquire():Bool return true;
	public inline function release():Void {}
}
