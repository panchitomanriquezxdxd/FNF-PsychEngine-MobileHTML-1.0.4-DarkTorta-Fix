package backend.web;

#if html5
/**
 * Lazy Lua 5.1 WebAssembly runtime for browser builds.
 *
 * The module and its matching WASM binary are loaded only when a caller asks
 * for Lua. This deliberately does not enable the native LuaJIT backend on JS.
 *
 * Note: this is the VM layer. Psych Engine's Lua callbacks/API still need to
 * be bridged before arbitrary Psych mods can be considered compatible.
 */
class WebLuaRuntime
{
	static inline var MODULE_URL:String = "https://cdn.jsdelivr.net/npm/wasmoon-lua5.1@1.18.12/dist/index.js";

	static var instance:Dynamic = null;
	static var pending:Dynamic = null;
	static var loadError:String = null;

	public static inline function isReady():Bool
		return instance != null;

	public static inline function getError():String
		return loadError;

	/** Initializes one shared Lua VM. Safe to call more than once. */
	public static function initialize(onReady:Bool->Void):Void
	{
		if (instance != null)
		{
			onReady(true);
			return;
		}

		if (pending != null)
		{
			pending.then(function(_:Dynamic) onReady(instance != null), function(error:Dynamic)
			{
				loadError = Std.string(error);
				onReady(false);
			});
			return;
		}

		try
		{
			// The package ESM resolves liblua5.1.wasm relative to its own module URL.
			pending = js.Syntax.code("import({0})", MODULE_URL)
				.then(function(module:Dynamic) return module.Lua.create())
				.then(function(lua:Dynamic)
				{
					instance = lua;
					return true;
				});

			pending.then(function(_:Dynamic) onReady(instance != null), function(error:Dynamic)
			{
				loadError = Std.string(error);
				pending = null;
				trace('WebLuaRuntime: could not initialize Lua 5.1: $loadError');
				onReady(false);
			});
		}
		catch (error:Dynamic)
		{
			loadError = Std.string(error);
			pending = null;
			trace('WebLuaRuntime: could not load Lua 5.1 module: $loadError');
			onReady(false);
		}
	}

	/** Executes Lua source synchronously after initialize() has completed. */
	public static function execute(source:String):Dynamic
	{
		if (instance == null) throw "Lua 5.1 runtime is not initialized";
		return instance.doStringSync(source);
	}

	/** Releases the shared VM. The next initialize() call creates a fresh one. */
	public static function shutdown():Void
	{
		if (instance != null)
		{
			try instance.global.close() catch (error:Dynamic) trace(error);
			instance = null;
		}
		pending = null;
		loadError = null;
	}
}
#end
