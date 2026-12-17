package backend.web;

#if html5
import flixel.FlxSprite;
import flixel.FlxCamera;
import states.PlayState;
import backend.Paths;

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
	static var loadedScripts:Map<String, Bool> = [];
	static var luaSprites:Map<String, FlxSprite> = [];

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
					registerPsychCallbacks();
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


	/** Loads a script once into the shared Lua state and invokes its onCreate callback. */
	public static function loadScript(path:String, source:String):Bool
	{
		if (!isReady() || loadedScripts.exists(path)) return false;
		try
		{
			execute(source);
			loadedScripts.set(path, true);
			call("onCreate", []);
			return true;
		}
		catch (error:Dynamic)
		{
			trace('WebLuaRuntime: error loading $path: $error');
			return false;
		}
	}

	/** Dispatches a Psych-style callback to the currently loaded Lua environment. */
	public static function call(name:String, args:Array<Dynamic> = null):Dynamic
	{
		if (!isReady()) return null;
		try
		{
			var callback:Dynamic = instance.global.get(name);
			if (callback == null || !Reflect.isFunction(callback)) return null;
			return Reflect.callMethod(null, callback, args == null ? [] : args);
		}
		catch (error:Dynamic)
		{
			trace('WebLuaRuntime: callback $name failed: $error');
			return null;
		}
	}

	public static function set(name:String, value:Dynamic):Void
	{
		if (isReady()) instance.global.set(name, value);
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
		loadedScripts = [];
		luaSprites = [];
		loadError = null;
	}
}
#end
