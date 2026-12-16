package backend;

#if html5
import openfl.utils.Assets;
import openfl.utils.AssetType;

/**
 * Downloads groups of assets that were left out of the up-front preload
 * (`embed="false"` in Project.xml) so the rest of the engine can keep reading them
 * synchronously through `Assets.getSound`/`getBitmapData`/`getText`.
 *
 * Browsers can only fetch files asynchronously, and the engine expects everything to be
 * available the moment it asks for it, so this is called by `LoadingState` before a song starts.
 */
class WebPrefetch
{
	/** How many files are downloaded at the same time. */
	static inline var CONCURRENCY:Int = 6;

	static final TYPES:Array<AssetType> = [IMAGE, SOUND, MUSIC, TEXT];

	/**
	 * Fetches every not-yet-loaded asset whose id starts with one of `prefixes`.
	 * @param onProgress called with (finished, total) every time a file completes
	 * @param onDone     called once everything finished (failed files are logged and skipped)
	 */
	public static function run(prefixes:Array<String>, onProgress:(Int, Int) -> Void, onDone:Void->Void):Void
	{
		var jobs:Array<{id:String, type:AssetType}> = [];
		var seen:Map<String, Bool> = [];

		for (type in TYPES)
		{
			for (id in Assets.list(type))
			{
				if (seen.exists(id) || !matches(id, prefixes) || Assets.isLocal(id, type))
					continue;

				seen.set(id, true);
				jobs.push({id: id, type: type});
			}
		}

		var total:Int = jobs.length;
		if (total == 0)
		{
			onDone();
			return;
		}

		var finished:Int = 0;
		var next:Int = 0;
		var active:Int = 0;

		function pump():Void
		{
			while (active < CONCURRENCY && next < total)
			{
				var job = jobs[next++];
				active++;
				load(job.id, job.type, function(ok:Bool)
				{
					if (!ok) trace('WebPrefetch: could not download ${job.id}');
					active--;
					finished++;
					onProgress(finished, total);

					if (finished == total) onDone();
					else pump();
				});
			}
		}

		onProgress(0, total);
		pump();
	}

	static function matches(id:String, prefixes:Array<String>):Bool
	{
		for (prefix in prefixes)
			if (id.startsWith(prefix)) return true;
		return false;
	}

	static function load(id:String, type:AssetType, doneOnce:Bool->Void):Void
	{
		// Evita contar dos veces el mismo archivo (p. ej. si un callback lanza una excepcion
		// despues de que la descarga ya termino y caemos en el catch de abajo).
		var called:Bool = false;
		function done(ok:Bool):Void
		{
			if (called) return;
			called = true;
			doneOnce(ok);
		}

		try
		{
			switch (type)
			{
				case IMAGE:
					Assets.loadBitmapData(id).onComplete(_ -> done(true)).onError(_ -> done(false));
				case SOUND:
					Assets.loadSound(id).onComplete(_ -> done(true)).onError(_ -> done(false));
				case MUSIC:
					Assets.loadMusic(id).onComplete(_ -> done(true)).onError(_ -> done(false));
				default:
					Assets.loadText(id).onComplete(_ -> done(true)).onError(_ -> done(false));
			}
		}
		catch (e:Dynamic)
		{
			trace('WebPrefetch: error while requesting $id: $e');
			done(false);
		}
	}
}
#end
