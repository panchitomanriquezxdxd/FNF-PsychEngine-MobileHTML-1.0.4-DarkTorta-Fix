package backend.web;

#if html5
import flixel.FlxSprite;
import flixel.FlxG;
import flixel.util.FlxTimer;
import objects.Character;
import states.PlayState;
import backend.Paths;
import openfl.utils.Assets;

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
	static var transpiler:Dynamic = null;
	static var translatedScripts:Map<String, String> = [];
	static var jsApi:Map<String, Dynamic> = [];
	static var jsScriptSetters:Map<String, Dynamic> = [];
	static var pending:Dynamic = null;
	static var loadError:String = null;
	static var loadedScripts:Map<String, Bool> = [];
	static var queuedScripts:Map<String, Bool> = [];
	static var pendingScripts:Array<{path:String, source:String}> = [];
	static var scriptEnvironments:Map<String, Dynamic> = [];
	static var scriptCallbacks:Map<String, Map<String, Dynamic>> = [];
	static var scriptOrder:Array<String> = [];
	static var callbackNames:Array<String> = ["onCreate", "onCreatePost", "onUpdate", "onUpdatePost", "onBeatHit", "onStepHit", "onSectionHit", "onCountdownStarted", "onCountdownTick", "onSongStart", "onSongEnd", "onPause", "onResume", "onGameOver", "onDestroy", "onEvent", "onSpawnNote", "onTimerCompleted", "onTweenCompleted", "goodNoteHitPre", "goodNoteHit", "opponentNoteHitPre", "opponentNoteHit", "noteMiss"];
	static var luaSprites:Map<String, FlxSprite> = [];
	static var luaTimers:Map<String, FlxTimer> = [];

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
				pending = null;
				onReady(false);
			});
			return;
		}

		try
		{
			// The package ESM resolves liblua5.1.wasm relative to its own module URL.
			var transpilerLoad:Dynamic;
			try
			{
				var transpilerSource = Assets.getText("assets/web/lua2js.js");
				transpilerLoad = js.Syntax.code("import(URL.createObjectURL(new Blob([{0}], {type: 'text/javascript'})))", transpilerSource)
					.then(function(module:Dynamic)
					{
						transpiler = module;
						return true;
					}, function(error:Dynamic)
					{
						trace('WebLuaRuntime: transpiler unavailable: $error');
						return false;
					});
			}
			catch (transpilerError:Dynamic)
			{
				trace('WebLuaRuntime: could not read transpiler asset: $transpilerError');
				transpilerLoad = js.Syntax.code("Promise.resolve(false)");
			}
			pending = transpilerLoad
				.then(function(_:Dynamic) return js.Syntax.code("import({0})", MODULE_URL))
				.then(function(module:Dynamic) return module.Lua.create())
				.then(function(lua:Dynamic)
				{
					instance = lua;
					Reflect.setField(js.Browser.window, "__psychLuaRuntime", {
						execute: function(source:String):Dynamic return WebLuaRuntime.execute(source)
					});
					registerPsychCallbacks();
					flushPendingScripts();
					return true;
				});

			pending.then(function(_:Dynamic) onReady(instance != null), function(error:Dynamic)
			{
				loadError = Std.string(error);
				pending = null;
				queuedScripts = [];
				pendingScripts = [];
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

	static function setGlobal(global:Dynamic, name:String, value:Dynamic):Void
	{
		var setter = Reflect.field(global, "set");
		Reflect.callMethod(global, setter, [name, value]);
		jsApi.set(name, value);
	}

	/** Wasmoon LuaTable uses $get/$set to access Lua keys safely. */
	static function getTableValue(table:Dynamic, name:String):Dynamic
	{
		var getter = Reflect.field(table, "$get");
		return getter == null ? Reflect.field(table, name) : Reflect.callMethod(table, getter, [name]);
	}

	static function setTableValue(table:Dynamic, name:String, value:Dynamic):Void
	{
		var setter = Reflect.field(table, "$set");
		if (setter != null) Reflect.callMethod(table, setter, [name, value]);
		else Reflect.setField(table, name, value);
	}

	/** Registers the browser-safe core of the Psych Lua API. */
	static function registerPsychCallbacks():Void
	{
		if (instance == null) return;
		var g:Dynamic = instance.global;
		setGlobal(g, "debugPrint", function(message:Dynamic, ?color:Dynamic) trace(Std.string(message)));
		setGlobal(g, "makeLuaSprite", function(tag:String, image:String, ?x:Float = 0, ?y:Float = 0)
		{
			var sprite = new FlxSprite(x, y);
			if (image != null && image.length > 0) sprite.loadGraphic(Paths.image(image));
			luaSprites.set(tag, sprite);
			return true;
		});
		setGlobal(g, "makeAnimatedLuaSprite", function(tag:String, image:String, ?x:Float = 0, ?y:Float = 0)
		{
			var sprite = new FlxSprite(x, y);
			if (image != null && image.length > 0) sprite.frames = Paths.getSparrowAtlas(image);
			luaSprites.set(tag, sprite);
			return true;
		});
		setGlobal(g, "addLuaSprite", function(tag:String, ?front:Bool = false)
		{
			var sprite = luaSprites.get(tag);
			var game = PlayState.instance;
			if (sprite != null && game != null && game.members.indexOf(sprite) < 0)
			{
				if (!front && game.gf != null && game.members.indexOf(game.gf) >= 0)
					game.insert(game.members.indexOf(game.gf), sprite);
				else game.add(sprite);
			}
			return sprite != null;
		});
		setGlobal(g, "removeLuaSprite", function(tag:String, ?destroy:Bool = true)
		{
			var sprite = luaSprites.get(tag);
			if (sprite != null)
			{
				if (PlayState.instance != null) PlayState.instance.remove(sprite, true);
				if (destroy) luaSprites.remove(tag);
			}
			return sprite != null;
		});
		setGlobal(g, "scaleObject", function(tag:String, x:Float, y:Float)
		{
			var sprite = luaSprites.get(tag);
			if (sprite != null) { sprite.scale.set(x, y); sprite.updateHitbox(); }
			return sprite != null;
		});
		setGlobal(g, "setObjectCamera", function(tag:String, camera:String)
		{
			var sprite = luaSprites.get(tag);
			var game = PlayState.instance;
			if (sprite != null && game != null)
			{
				sprite.cameras = [switch (camera.toLowerCase()) { case "hud" | "camhud": game.camHUD; case "other" | "camother": game.camOther; default: game.camGame; }];
				return true;
			}
			return false;
		});
		setGlobal(g, "setScrollFactor", function(tag:String, x:Float, ?y:Float)
		{
			var sprite = luaSprites.get(tag);
			if (sprite != null) sprite.scrollFactor.set(x, y == null ? x : y);
			return sprite != null;
		});
		setGlobal(g, "addAnimationByPrefix", function(tag:String, name:String, prefix:String, ?fps:Int = 24, ?loop:Bool = true)
		{
			var sprite = luaSprites.get(tag);
			if (sprite != null) sprite.animation.addByPrefix(name, prefix, fps, loop);
			return sprite != null;
		});
		setGlobal(g, "objectPlayAnimation", function(tag:String, name:String, ?force:Bool = false)
		{
			var sprite = luaSprites.get(tag);
			if (sprite != null) sprite.animation.play(name, force);
			return sprite != null;
		});
		setGlobal(g, "getProperty", function(path:String)
		{
			var parts = path.split(".");
			var sprite = parts.length > 0 ? luaSprites.get(parts[0]) : null;
			return sprite != null ? getPath(sprite, parts.slice(1).join(".")) : getPath(PlayState.instance, path);
		});
		setGlobal(g, "setProperty", function(path:String, value:Dynamic)
		{
			var parts = path.split(".");
			var sprite = parts.length > 0 ? luaSprites.get(parts[0]) : null;
			return sprite != null ? setPath(sprite, parts.slice(1).join("."), value) : setPath(PlayState.instance, path, value);
		});
		setGlobal(g, "getPropertyFromClass", function(className:String, field:String)
		{
			var cls = Type.resolveClass(className);
			return cls == null ? null : getPath(cls, field);
		});
		setGlobal(g, "setPropertyFromClass", function(className:String, field:String, value:Dynamic)
		{
			var cls = Type.resolveClass(className);
			return cls == null ? null : setPath(cls, field, value);
		});
		setGlobal(g, "getPropertyFromGroup", function(group:String, index:Int, field:String)
		{
			var collection:Dynamic = getPath(PlayState.instance, group);
			if (collection == null) return null;
			if (Reflect.hasField(collection, "members")) collection = Reflect.field(collection, "members");
			if (!Std.isOfType(collection, Array) || index < 0 || index >= collection.length) return null;
			return getPath(collection[index], field);
		});
		setGlobal(g, "setPropertyFromGroup", function(group:String, index:Int, field:String, value:Dynamic)
		{
			var collection:Dynamic = getPath(PlayState.instance, group);
			if (collection == null) return null;
			if (Reflect.hasField(collection, "members")) collection = Reflect.field(collection, "members");
			if (!Std.isOfType(collection, Array) || index < 0 || index >= collection.length) return null;
			return setPath(collection[index], field, value);
		});
		setGlobal(g, "triggerEvent", function(name:String, ?value1:String = "", ?value2:String = "")
		{
			if (PlayState.instance != null) PlayState.instance.triggerEvent(name, value1, value2, FlxG.sound.music != null ? FlxG.sound.music.time : 0);
			return true;
		});
		setGlobal(g, "playSound", function(sound:String, ?volume:Float = 1, ?tag:String = "")
		{
			if (sound != null && sound.length > 0) FlxG.sound.play(Paths.sound(sound), volume);
			return true;
		});
		setGlobal(g, "getObjectOrder", function(tag:String)
		{
			var sprite = luaSprites.get(tag);
			return PlayState.instance != null && sprite != null ? PlayState.instance.members.indexOf(sprite) : -1;
		});
		setGlobal(g, "setObjectOrder", function(tag:String, order:Int)
		{
			var game = PlayState.instance;
			var sprite = luaSprites.get(tag);
			if (game == null || sprite == null) return false;
			game.remove(sprite, false);
			game.insert(Std.int(Math.max(0, Math.min(order, game.members.length))), sprite);
			return true;
		});
		setGlobal(g, "characterPlayAnim", function(character:String, animation:String, ?force:Bool = false)
		{
			var char = getCharacter(character);
			if (char != null) char.playAnim(animation, force);
			return char != null;
		});
		setGlobal(g, "setCharacterX", function(character:String, x:Float)
		{
			var char = getCharacter(character);
			if (char != null) char.x = x;
			return char != null;
		});
		setGlobal(g, "setCharacterY", function(character:String, y:Float)
		{
			var char = getCharacter(character);
			if (char != null) char.y = y;
			return char != null;
		});
		setGlobal(g, "getCharacterX", function(character:String)
		{
			var char = getCharacter(character);
			return char == null ? 0 : char.x;
		});
		setGlobal(g, "getCharacterY", function(character:String)
		{
			var char = getCharacter(character);
			return char == null ? 0 : char.y;
		});
		setGlobal(g, "runTimer", function(tag:String, time:Float, ?loops:Int = 1)
		{
			var old = luaTimers.get(tag);
			if (old != null) old.cancel();
			var timer = new FlxTimer();
			luaTimers.set(tag, timer);
			timer.start(time, function(t:FlxTimer)
			{
				call("onTimerCompleted", [tag, loops, t.loopsLeft]);
				if (t.finished) luaTimers.remove(tag);
			}, loops);
			return true;
		});
		setGlobal(g, "cancelTimer", function(tag:String)
		{
			var timer = luaTimers.get(tag);
			if (timer != null) { timer.cancel(); luaTimers.remove(tag); }
			return timer != null;
		});
		setGlobal(g, "cameraShake", function(camera:String, intensity:Float, duration:Float)
		{
			var game = PlayState.instance;
			if (game == null) return false;
			var target = camera.toLowerCase() == "hud" ? game.camHUD : game.camGame;
			target.shake(intensity, duration);
			return true;
		});
	}

	static function getCharacter(name:String):Character
	{
		var game = PlayState.instance;
		if (game == null) return null;
		return switch (name.toLowerCase())
		{
			case "boyfriend" | "bf" | "0": game.boyfriend;
			case "dad" | "opponent" | "1": game.dad;
			case "gf" | "girlfriend" | "2": game.gf;
			default: null;
		}
	}

	static function getPath(root:Dynamic, path:String):Dynamic
	{
		if (root == null || path == null) return null;
		var value:Dynamic = root;
		var parts = path.replace("[", ".").replace("]", "").split(".");
		for (part in parts)
		{
			if (value == null) return null;
			var index = Std.parseInt(part);
			if (Std.isOfType(value, Array) && index != null)
			{
				var array:Array<Dynamic> = cast value;
				if (index < 0 || index >= array.length) return null;
				value = array[index];
			}
			else value = Reflect.getProperty(value, part);
		}
		return value;
	}

	static function setPath(root:Dynamic, path:String, value:Dynamic):Dynamic
	{
		if (root == null || path == null) return null;
		var parts = path.replace("[", ".").replace("]", "").split(".");
		var target:Dynamic = root;
		for (i in 0...(parts.length - 1))
		{
			var index = Std.parseInt(parts[i]);
			if (Std.isOfType(target, Array) && index != null)
			{
				var array:Array<Dynamic> = cast target;
				if (index < 0 || index >= array.length) return null;
				target = array[index];
			}
			else target = Reflect.getProperty(target, parts[i]);
			if (target == null) return null;
		}
		var last = parts[parts.length - 1];
		var lastIndex = Std.parseInt(last);
		if (Std.isOfType(target, Array) && lastIndex != null)
		{
			var array:Array<Dynamic> = cast target;
			if (lastIndex < 0 || lastIndex >= array.length) return null;
			array[lastIndex] = value;
		}
		else Reflect.setProperty(target, last, value);
		return value;
	}

	/** Converts Lua source into JavaScript with the vendored Pyroeis lua2js transpiler. */
	public static function translateToJavaScript(luaSource:String):String
	{
		if (luaSource == null) throw "Lua source cannot be null";
		if (transpiler == null) throw "Lua-to-JavaScript transpiler is not initialized";
		var result:Dynamic = transpiler.transpile(luaSource, {format: "none"});
		return result.code;
	}

	/** Executes Lua source synchronously after initialize() has completed. */
	public static function execute(source:String):Dynamic
	{
		if (instance == null) throw "Lua 5.1 runtime is not initialized";
		return instance.doStringSync(source);
	}


	/** Queue scripts until the asynchronous browser VM is ready. */
	public static function loadScript(path:String, source:String):Bool
	{
		if (loadedScripts.exists(path) || queuedScripts.exists(path)) return false;
		if (source == null) return false;
		if (!isReady())
		{
			queuedScripts.set(path, true);
			pendingScripts.push({path: path, source: source});
			if (pending == null)
				initialize(function(ok)
				{
					if (!ok) trace('WebLuaRuntime: queued scripts could not be initialized: $loadError');
				});
			return true;
		}
		return loadScriptNow(path, source);
	}

	static function flushPendingScripts():Void
	{
		var queue = pendingScripts;
		pendingScripts = [];
		for (item in queue)
		{
			queuedScripts.remove(item.path);
			loadScriptNow(item.path, item.source);
		}
	}

	/**
	 * Each mod script receives its own Lua 5.1 environment. Unassigned globals
	 * still resolve through _G, while variables and callbacks declared by one
	 * script no longer overwrite those declared by another.
	 */
	static function loadScriptNow(path:String, source:String):Bool
	{
		if (!isReady() || loadedScripts.exists(path)) return false;
		if (transpiler != null)
		{
			try
			{
				var translated:Dynamic = transpiler.transpile(source, {format: "none"});
				translatedScripts.set(path, translated.code);
				var warnings:Array<Dynamic> = cast translated.warnings;
				var globals:Array<String> = cast translated.freeGlobals;
				var dynamicGlobals = ["curBeat", "curStep", "curDecBeat", "curDecStep", "mustHitSection", "crochet", "stepCrochet", "songLength", "songName", "difficulty", "bpm", "rating", "ratingName", "ratingFC", "health", "score", "misses", "hits", "combo", "cameraX", "cameraY", "screenWidth", "screenHeight", "downscroll", "middlescroll", "botPlay", "inGameOver", "playbackRate", "songSpeed", "startedCountdown", "endingSong", "isStoryMode", "boyfriendName", "dadName", "gfName"];
				var supported = warnings.length == 0;
				for (global in globals)
					if (!jsApi.exists(global) && dynamicGlobals.indexOf(global) < 0) supported = false;
				if (supported)
				{
					var callbacks = executeTranslated(path, translated);
					loadedScripts.set(path, true);
					scriptCallbacks.set(path, callbacks);
					scriptOrder.push(path);
					var onCreate = callbacks.get("onCreate");
					if (onCreate != null) Reflect.callMethod(null, onCreate, []);
					return true;
				}
				if (warnings.length > 0)
					trace('WebLuaRuntime: $path has ${warnings.length} unsupported Lua construct(s); using Lua 5.1 fallback.');
				else
					trace('WebLuaRuntime: $path references unsupported globals; using Lua 5.1 fallback.');
			}
			catch (translationError:Dynamic)
				trace('WebLuaRuntime: JavaScript execution failed for $path; using Lua 5.1 fallback: $translationError');
		}
		return loadLuaScriptNow(path, source);
	}

	/** Executes transpiled JavaScript in an isolated function scope and exports Psych callbacks. */
	static function executeTranslated(path:String, translated:Dynamic):Map<String, Dynamic>
	{
		var globals:Array<String> = cast translated.freeGlobals;
		var exports:Array<String> = cast translated.exports;
		var callbackFields:Array<String> = [];
		for (name in callbackNames)
			if (exports.indexOf(name) >= 0) callbackFields.push(name + ":" + name);
		var setterBody = "";
		for (name in globals)
			setterBody += "if(name === " + haxe.Json.stringify(name) + ") " + name + " = value;";
		var body = translated.code + "\\nreturn {callbacks:{" + callbackFields.join(",") + "},set:function(name,value){" + setterBody + "}};";
		var constructorArgs:Array<Dynamic> = globals.copy();
		constructorArgs.push(body);
		var factory:Dynamic = js.Syntax.code("Function.apply(null, {0})", constructorArgs);
		var values:Array<Dynamic> = [for (name in globals) jsApi.get(name)];
		var environment:Dynamic = js.Syntax.code("{0}.apply(null, {1})", factory, values);
		var callbacks:Map<String, Dynamic> = [];
		for (name in callbackNames)
		{
			var callback = Reflect.field(environment.callbacks, name);
			if (callback != null && Reflect.isFunction(callback)) callbacks.set(name, callback);
		}
		jsScriptSetters.set(path, environment.set);
		return callbacks;
	}

	static function loadLuaScriptNow(path:String, source:String):Bool
	{
		if (!isReady() || loadedScripts.exists(path)) return false;
		try
		{
			setGlobal(instance.global, "__psych_source", source);
			execute("local __chunk, __err = loadstring(__psych_source); if not __chunk then error(__err) end; local __env = setmetatable({}, {__index = _G}); setfenv(__chunk, __env); __chunk(); __psych_last_env = __env; __psych_source = nil");
			var env:Dynamic = instance.global.get("__psych_last_env");
			setGlobal(instance.global, "__psych_last_env", null);
			if (env == null) throw "Lua script environment was not created";

			var callbacks:Map<String, Dynamic> = [];
			for (name in callbackNames)
			{
				var callback:Dynamic = getTableValue(env, name);
				if (callback != null && Reflect.isFunction(callback)) callbacks.set(name, callback);
			}
			scriptEnvironments.set(path, env);
			loadedScripts.set(path, true);
			scriptCallbacks.set(path, callbacks);
			scriptOrder.push(path);
			var onCreate = callbacks.get("onCreate");
			if (onCreate != null) Reflect.callMethod(null, onCreate, []);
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
			var result:Dynamic = null;
			for (path in scriptOrder)
			{
				var callbacks = scriptCallbacks.get(path);
				if (callbacks == null) continue;
				var callback = callbacks.get(name);
				if (callback == null) continue;
				try
				{
					var value:Dynamic = Reflect.callMethod(null, callback, args == null ? [] : args);
					if (value != null) result = value;
				}
				catch (scriptError:Dynamic)
					trace('WebLuaRuntime: $name failed in $path: $scriptError');
			}
			return result;
		}
		catch (error:Dynamic)
		{
			trace('WebLuaRuntime: callback $name failed: $error');
			return null;
		}
	}

	public static function set(name:String, value:Dynamic):Void
	{
		if (!isReady()) return;
		instance.global.set(name, value);
		jsApi.set(name, value);
		for (setter in jsScriptSetters)
			Reflect.callMethod(null, setter, [name, value]);
		for (env in scriptEnvironments)
			setTableValue(env, name, value);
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
		queuedScripts = [];
		pendingScripts = [];
		scriptEnvironments = [];
		scriptCallbacks = [];
		translatedScripts = [];
		jsApi = [];
		jsScriptSetters = [];
		transpiler = null;
		scriptOrder = [];
		luaSprites = [];
		for (timer in luaTimers) timer.cancel();
		luaTimers = [];
		loadError = null;
	}
}
#end
