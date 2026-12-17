package backend.web;

#if html5
import haxe.io.Bytes;
import haxe.io.BytesInput;
import openfl.display.BitmapData;
import openfl.media.Sound;
import openfl.utils.Assets;
import openfl.utils.ByteArray;
import lime.media.AudioBuffer;

using StringTools;

/**
 * A tiny in-memory file system for the web build, so the engine's mod code (which was written
 * against `sys.FileSystem` / `sys.io.File`) can run unchanged in a browser.
 *
 * - Mods are imported from `.zip` files and live under `mods/<name>/...`.
 * - Everything is kept in memory; imported zips and files the game saves are mirrored into IndexedDB
 *   so they survive a page reload.
 * - Paths under `assets/` are answered from the bundled asset library, so code that probes the
 *   game's own folders keeps working.
 * - Browsers can only decode images and audio asynchronously, so those are decoded when a mod is
 *   mounted and handed out synchronously afterwards (see `getBitmap` / `getSound`).
 */
class WebFS
{
	/** Zips bigger than this are refused, decoded mods can take several times their size in memory. */
	public static inline var MAX_ZIP_BYTES:Int = 400 * 1024 * 1024;

	static var files:Map<String, Bytes> = [];
	static var dirs:Map<String, Bool> = ['' => true, 'mods' => true];

	/** Decoded images. The engine disposes the BitmapDatas it is handed, so the Image is kept and wrapped anew each time. */
	static var bitmaps:Map<String, lime.graphics.Image> = [];
	static var sounds:Map<String, Sound> = [];

	/** Mods currently mounted (folder name -> every file path that belongs to it). */
	static var mounted:Map<String, Array<String>> = [];

	static var db:Dynamic = null;
	static var assetIndex:Map<String, Map<String, Bool>> = null;

	// ---------------------------------------------------------------- paths

	public static function norm(path:String):String
	{
		if (path == null) return '';
		path = path.replace('\\', '/');
		while (path.startsWith('./')) path = path.substr(2);
		while (path.contains('//')) path = path.replace('//', '/');
		while (path.length > 0 && path.endsWith('/')) path = path.substr(0, path.length - 1);
		return path;
	}

	static function parentOf(path:String):String
	{
		var i = path.lastIndexOf('/');
		return i < 0 ? '' : path.substr(0, i);
	}

	/** Accept MP3 and OGG interchangeably, including uppercase extensions in imported mods. */
	static function resolve(path:String):String
	{
		if (files.exists(path)) return path;
		var lower = path.toLowerCase();
		var alternate:String = null;
		if (lower.endsWith('.mp3')) alternate = path.substr(0, path.length - 4) + '.ogg';
		else if (lower.endsWith('.ogg')) alternate = path.substr(0, path.length - 4) + '.mp3';
		if (alternate != null && files.exists(alternate)) return alternate;

		// ZIP entries may use uppercase or mixed-case file names/extensions.
		for (candidate in files.keys())
		{
			if (candidate.toLowerCase() == lower) return candidate;
			if (alternate != null && candidate.toLowerCase() == alternate.toLowerCase()) return candidate;
		}
		return path;
	}

	static inline function isAssetPath(path:String):Bool
		return path.startsWith('assets/') || path == 'assets';

	static function addDirs(path:String):Void
	{
		var dir = parentOf(path);
		while (dir.length > 0 && !dirs.exists(dir))
		{
			dirs.set(dir, true);
			dir = parentOf(dir);
		}
	}

	// ---------------------------------------------------------------- bundled assets as a folder tree

	static function buildAssetIndex():Void
	{
		assetIndex = [];
		for (id in Assets.list())
		{
			var parts = id.split('/');
			var dir = '';
			for (i in 0...parts.length)
			{
				var children = assetIndex.get(dir);
				if (children == null) assetIndex.set(dir, children = []);
				children.set(parts[i], true);
				dir = (dir == '') ? parts[i] : dir + '/' + parts[i];
			}
		}
	}

	static function assetChildren(dir:String):Map<String, Bool>
	{
		if (assetIndex == null) buildAssetIndex();
		return assetIndex.get(dir);
	}

	// ---------------------------------------------------------------- file system API (used by the shims)

	public static function exists(path:String):Bool
	{
		path = norm(path);
		if (files.exists(resolve(path)) || dirs.exists(path)) return true;
		if (isAssetPath(path)) return Assets.exists(path) || assetChildren(path) != null;
		return false;
	}

	public static function isDirectory(path:String):Bool
	{
		path = norm(path);
		if (dirs.exists(path)) return true;
		return isAssetPath(path) && !Assets.exists(path) && assetChildren(path) != null;
	}

	public static function readDirectory(path:String):Array<String>
	{
		path = norm(path);
		var out:Map<String, Bool> = [];

		for (p in files.keys())
			if (parentOf(p) == path) out.set(p.substr(path.length == 0 ? 0 : path.length + 1), true);
		for (d in dirs.keys())
			if (d != '' && parentOf(d) == path) out.set(d.substr(path.length == 0 ? 0 : path.length + 1), true);

		if (isAssetPath(path))
		{
			var children = assetChildren(path);
			if (children != null) for (c in children.keys()) out.set(c, true);
		}

		return [for (k in out.keys()) k];
	}

	public static function createDirectory(path:String):Void
	{
		path = norm(path);
		if (path.length == 0) return;
		dirs.set(path, true);
		addDirs(path);
	}

	public static function getBytes(path:String):Bytes
	{
		path = norm(path);
		var real = resolve(path);
		var b = files.get(real);
		if (b != null) return b;

		if (isAssetPath(path) && Assets.exists(path))
		{
			var data:ByteArray = Assets.getBytes(path);
			if (data != null) return Bytes.ofData(data);
		}
		throw 'File not found: $path';
	}

	public static function getContent(path:String):String
		return getBytes(path).toString();

	/** Writes a file and mirrors it into IndexedDB so it is still there after a reload. */
	public static function saveBytes(path:String, bytes:Bytes):Void
	{
		path = norm(path);
		setFile(path, bytes);
		dbPut('files', path, bytes.getData());
	}

	public static function deleteFile(path:String):Void
	{
		path = norm(path);
		files.remove(path);
		bitmaps.remove(path);
		sounds.remove(path);
		dbDelete('files', path);
	}

	static function setFile(path:String, bytes:Bytes):Void
	{
		files.set(path, bytes);
		bitmaps.remove(path);
		sounds.remove(path);
		addDirs(path);
	}

	// ---------------------------------------------------------------- decoded media (replacements for X.fromFile)

	public static function getBitmap(path:String):BitmapData
	{
		var image = bitmaps.get(resolve(norm(path)));
		return image == null ? null : BitmapData.fromImage(image.clone());
	}

	public static function getSound(path:String):Sound
		return sounds.get(resolve(norm(path)));

	public static function hasFile(path:String):Bool
		return files.exists(resolve(norm(path)));

	static function isImage(p:String):Bool
	{
		p = p.toLowerCase();
		return p.endsWith('.png') || p.endsWith('.jpg') || p.endsWith('.jpeg') || p.endsWith('.gif') || p.endsWith('.webp');
	}

	static function isAudio(p:String):Bool
	{
		p = p.toLowerCase();
		return p.endsWith('.mp3') || p.endsWith('.ogg') || p.endsWith('.wav');
	}

	/** Song audio is big once decoded, so it is only decoded right before the song starts. */
	static function isLazy(p:String):Bool
		return isAudio(p) && p.contains('/songs/');

	/**
	 * Decodes every not-yet-decoded image/sound in `paths`, a few at a time.
	 * `onDone` always fires; files that fail to decode are logged and skipped.
	 */
	static function decode(paths:Array<String>, onProgress:(Int, Int) -> Void, onDone:Void->Void):Void
	{
		var jobs = [for (p in paths) if ((isImage(p) && !bitmaps.exists(p)) || (isAudio(p) && !sounds.exists(p))) p];
		var total = jobs.length;
		if (total == 0)
		{
			onDone();
			return;
		}

		var next = 0, active = 0, finished = 0;
		function pump():Void
		{
			while (active < 4 && next < total)
			{
				var path = jobs[next++];
				active++;
				decodeOne(path, function(ok:Bool)
				{
					if (!ok) trace('WebFS: could not decode $path');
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

	/** Re-encodes imported JPEGs at 90% quality in the browser, keeping their original dimensions. */
	static function optimizeJpeg(bytes:Bytes, done:Bytes->Void):Void
	{
		try
		{
			var blob:Dynamic = js.Syntax.code("new Blob([{0}], {type: 'image/jpeg'})", bytes.getData());
			var url:String = js.Syntax.code("URL.createObjectURL({0})", blob);
			var img:Dynamic = js.Syntax.code("new Image()");
			img.onload = function()
			{
				try
				{
					var canvas:Dynamic = js.Syntax.code("document.createElement('canvas')");
					canvas.width = img.naturalWidth;
					canvas.height = img.naturalHeight;
					canvas.getContext('2d').drawImage(img, 0, 0);
					canvas.toBlob(function(output:Dynamic)
					{
						js.Syntax.code("URL.revokeObjectURL({0})", url);
						if (output == null || output.size >= bytes.length) return done(bytes);
						var reader = new js.html.FileReader();
						reader.onload = function() done(Bytes.ofData(reader.result));
						reader.onerror = function(_) done(bytes);
						reader.readAsArrayBuffer(output);
					}, 'image/jpeg', 0.90);
				}
				catch (e:Dynamic)
				{
					js.Syntax.code("URL.revokeObjectURL({0})", url);
					done(bytes);
				}
			};
			img.onerror = function(_) { js.Syntax.code("URL.revokeObjectURL({0})", url); done(bytes); };
			img.src = url;
		}
		catch (e:Dynamic) done(bytes);
	}

	static function decodeOne(path:String, done:Bool->Void):Void
	{
		var bytes = files.get(path);
		if (bytes == null) return done(false);
		try
		{
			if (isImage(path))
			{
				function loadImage(data:Bytes):Void
				{
					lime.graphics.Image.loadFromBytes(data)
						.onComplete(img -> { bitmaps.set(path, img); done(true); })
					.onError(_ -> done(false));
				}
				if (path.toLowerCase().endsWith('.jpg') || path.toLowerCase().endsWith('.jpeg'))
					optimizeJpeg(bytes, function(optimized) { files.set(path, optimized); loadImage(optimized); });
				else loadImage(bytes);
			}
			else
			{
				var buffer = AudioBuffer.fromBytes(bytes);
				if (buffer == null) return done(false);

				// fromBytes only builds the player; make Howler actually decode it now so it can play instantly later
				var howl:Dynamic = buffer.src;
				howl.once('load', function() { sounds.set(path, Sound.fromAudioBuffer(buffer)); done(true); });
				howl.once('loaderror', function() done(false));
				howl.load();
			}
		}
		catch (e:Dynamic)
		{
			trace('WebFS: decode error for $path: $e');
			done(false);
		}
	}

	/** Decodes the lazily-decoded song audio of a mod whose path contains `marker` (e.g. "/songs/bopeebo/"). */
	public static function prefetchMatching(marker:String, onProgress:(Int, Int) -> Void, onDone:Void->Void):Void
		decode([for (p in files.keys()) if (isLazy(p) && p.contains(marker)) p], onProgress, onDone);

	// ---------------------------------------------------------------- mods

	public static function getMountedMods():Array<String>
		return [for (k in mounted.keys()) k];

	/** Returns only the Lua scripts belonging to a mounted mod. An empty list means
	 *  the mod does not need the HTML5 Lua translation/runtime to be initialized.
	 */
	public static function getLuaScripts(modName:String):Array<String>
	{
		var paths = mounted.get(modName);
		if (paths == null) return [];
		return [for (path in paths) if (path.toLowerCase().endsWith('.lua')) path];
	}

	/** Finds a mounted mod asset by its relative asset path, preserving the mod's real path. */
	public static function findFile(path:String):String
	{
		path = norm(path);
		if (path.length == 0) return null;
		if (files.exists(resolve(path))) return resolve(path);
		var suffix = '/' + path;
		for (mod in mounted.keys())
		{
			var paths = mounted.get(mod);
			for (candidate in paths)
				if (candidate == path || candidate.endsWith(suffix))
					return candidate;
		}
		return null;
	}

	public static function hasLuaScripts(modName:String):Bool
		return getLuaScripts(modName).length > 0;

	/** Reject archive paths that could escape the virtual mod directory. */
	static function isSafeZipEntry(name:String):Bool
	{
		if (name == null || name.length == 0 || name.startsWith('/') || name.indexOf('\\') >= 0 || name.indexOf(':') >= 0)
			return false;
		for (part in name.split('/'))
			if (part == '..' || part == '.') return false;
		return true;
	}

	static function sanitize(name:String):String
	{
		var s = ~/[^A-Za-z0-9 _.\-]/g.replace(name, '_').trim();
		return s.length > 0 ? s : 'Imported Mod';
	}

	/**
	 * Unzips `zip` into `mods/<name>/` and decodes its media.
	 * @param fileName the zip's file name, used to name the mod when the zip has no folder of its own
	 * @param onStatus human readable progress ("Unzipping…")
	 * @param onDone   called with the mod's folder name, or null (and an error text) when it failed
	 */
	public static function importZip(fileName:String, zip:Bytes, onStatus:String->Void, onDone:(String, String) -> Void):Void
	{
		if (zip.length > MAX_ZIP_BYTES)
			return onDone(null, 'That file is too big (${Std.int(zip.length / 1048576)} MB). The limit is ${Std.int(MAX_ZIP_BYTES / 1048576)} MB.');

		var entries:Array<haxe.zip.Entry>;
		try entries = [for (e in haxe.zip.Reader.readZip(new BytesInput(zip))) e]
		catch (e:Dynamic) return onDone(null, 'That is not a valid .zip file.');

		var name = mountZip(fileName, entries, onStatus, function(modName:String)
		{
			if (modName == null) return onDone(null, 'The zip has no files in it.');
			dbPut('zips', modName, zip.getData());
			onDone(modName, null);
		});
		if (name == null) onDone(null, 'The zip has no files in it.');
	}

	/** Returns the mod's folder name (or null when empty). `done` fires once it's fully mounted. */
	static function mountZip(fileName:String, entries:Array<haxe.zip.Entry>, onStatus:String->Void, done:String->Void):String
	{
		var usable = [for (e in entries) if (isSafeZipEntry(e.fileName) && !e.fileName.endsWith('/') && !e.fileName.contains('__MACOSX/') && !e.fileName.endsWith('.DS_Store') && !e.fileName.endsWith('Thumbs.db')) e];
		if (usable.length == 0) return null;

		// A zip is either "files at the root" or "one folder holding the mod" (optionally inside mods/).
		var prefixLen = 0;
		var modName = sanitize(fileName.toLowerCase().endsWith('.zip') ? fileName.substr(0, fileName.length - 4) : fileName);
		for (_ in 0...2)
		{
			var rest = [for (e in usable) e.fileName.substr(prefixLen)];
			var tops:Map<String, Bool> = [];
			var rootFiles = 0;
			for (r in rest)
			{
				var i = r.indexOf('/');
				if (i < 0) rootFiles++;
				else tops.set(r.substr(0, i), true);
			}
			var topList = [for (k in tops.keys()) k];
			if (rootFiles == 0 && topList.length == 1)
			{
				if (topList[0].toLowerCase() == 'mods') prefixLen += 5; // "mods/"
				else
				{
					modName = sanitize(topList[0]);
					prefixLen += topList[0].length + 1;
					break;
				}
			}
			else break;
		}

		if (mounted.exists(modName)) removeMod(modName, false);

		var root = 'mods/$modName';
		createDirectory(root);
		var paths:Array<String> = [];
		var total = usable.length;
		var i = 0;

		// Inflating is CPU heavy: do it in slices so the page stays alive and the status updates.
		function slice():Void
		{
			var start = haxe.Timer.stamp();
			while (i < total && haxe.Timer.stamp() - start < 0.05)
			{
				var e = usable[i++];
				var rel = e.fileName.substr(prefixLen);
				if (rel.length == 0) continue;
				try
				{
					var path = '$root/$rel';
					setFile(path, inflate(e));
					paths.push(path);
				}
				catch (ex:Dynamic) trace('WebFS: could not unzip ${e.fileName}: $ex');
			}
			onStatus('Unzipping $modName ($i/$total)');
			if (i < total) haxe.Timer.delay(slice, 0);
			else
			{
				mounted.set(modName, paths);
				decode([for (p in paths) if (!isLazy(p)) p], (d, t) -> onStatus('Preparing $modName ($d/$t)'), function()
				{
					// Keep ordinary mods lightweight: download and initialize the Lua VM only when this mod contains .lua files.
					if (hasLuaScripts(modName))
						WebLuaRuntime.initialize(function(ok)
						{
							if (!ok) trace('WebFS: Lua scripts found in $modName, but the Lua 5.1 runtime could not be initialized.');
							done(modName);
						});
					else done(modName);
				});
			}
		}
		slice();
		return modName;
	}

	/** haxe.zip.Uncompress doesn't exist on JS, so inflate with the pure Haxe implementation. */
	static function inflate(e:haxe.zip.Entry):Bytes
	{
		if (!e.compressed) return e.data;
		var z = new haxe.zip.InflateImpl(new BytesInput(e.data), false, false); // raw deflate, no zlib header
		var out = new haxe.io.BytesBuffer();
		var buf = Bytes.alloc(65536);
		while (true)
		{
			var n = z.readBytes(buf, 0, buf.length);
			out.addBytes(buf, 0, n);
			if (n < buf.length) break;
		}
		return out.getBytes();
	}

	/** Deletes a mod's files from memory and, with `persist`, from the browser's storage. */
	public static function removeMod(name:String, persist:Bool = true):Void
	{
		var paths = mounted.get(name);
		if (paths != null)
			for (p in paths)
			{
				files.remove(p);
				bitmaps.remove(p);
				sounds.remove(p);
			}
		mounted.remove(name);

		var prefix = 'mods/$name/';
		for (d in [for (k in dirs.keys()) k])
			if (d == 'mods/$name' || d.startsWith(prefix)) dirs.remove(d);

		if (persist) dbDelete('zips', name);
	}

	// ---------------------------------------------------------------- startup / import UI helpers

	/** Opens the browser's file picker; `onPick` gets the chosen .zip's name and contents. */
	public static function pickZip(onPick:(String, Bytes) -> Void):Void
	{
		var input:js.html.InputElement = cast js.Browser.document.createElement('input');
		input.type = 'file';
		input.accept = '.zip,application/zip';
		input.style.display = 'none';
		input.onchange = function()
		{
			var file = input.files.item(0);
			js.Browser.document.body.removeChild(input);
			if (file == null) return;
			var reader = new js.html.FileReader();
			reader.onload = () -> onPick(file.name, Bytes.ofData(reader.result));
			reader.readAsArrayBuffer(file);
		};
		js.Browser.document.body.appendChild(input);
		input.click();
	}

	static var panel:js.html.DivElement = null;

	static function makeButton(label:String, onClick:Void->Void):js.html.ButtonElement
	{
		var b = js.Browser.document.createButtonElement();
		b.textContent = label;
		b.style.cssText = 'display:block;width:100%;margin:6px 0;padding:10px 14px;font:bold 15px sans-serif;color:#fff;background:#3b2a6b;border:2px solid #fff;border-radius:8px;cursor:pointer;touch-action:manipulation';
		b.onclick = function(_) onClick();
		return b;
	}

	/**
	 * Shows the "import / remove mod" buttons over the game (they are plain page buttons so they work
	 * with mouse and touch). `selected` returns the folder of the mod highlighted in the menu, or null.
	 * `refresh` is called after a mod was added or removed so the menu can reload its list.
	 */
	public static function showModButtons(selected:Void->String, refresh:Void->Void):Void
	{
		hideModButtons();
		panel = js.Browser.document.createDivElement();
		panel.style.cssText = 'position:fixed;top:10px;right:10px;width:190px;z-index:20';

		panel.appendChild(makeButton('IMPORT MOD (.zip)', function()
		{
			pickZip(function(name:String, bytes:Bytes)
			{
				importZip(name, bytes, status, function(mod:String, error:String)
				{
					status(null);
					if (error != null) js.Browser.window.alert(error);
					else refresh();
				});
			});
		}));

		panel.appendChild(makeButton('REMOVE SELECTED MOD', function()
		{
			var mod = selected();
			if (mod == null || !mounted.exists(mod))
			{
				js.Browser.window.alert('Select one of the imported mods in the list first.');
				return;
			}
			if (js.Browser.window.confirm('Remove "$mod"? It will be deleted from this browser.'))
			{
				removeMod(mod);
				refresh();
			}
		}));

		js.Browser.document.body.appendChild(panel);
	}

	public static function hideModButtons():Void
	{
		if (panel != null && panel.parentNode != null) panel.parentNode.removeChild(panel);
		panel = null;
	}

	static var overlay:js.html.DivElement = null;

	/** Shows (or, with null, hides) a plain text message over the game while mods load. */
	public static function status(text:String):Void
	{
		if (text == null)
		{
			if (overlay != null) overlay.parentNode.removeChild(overlay);
			overlay = null;
			return;
		}
		if (overlay == null)
		{
			overlay = js.Browser.document.createDivElement();
			overlay.style.cssText = 'position:fixed;left:0;right:0;bottom:12px;text-align:center;color:#fff;font:16px sans-serif;text-shadow:0 0 4px #000;z-index:10;pointer-events:none';
			js.Browser.document.body.appendChild(overlay);
		}
		overlay.textContent = text;
	}

	/** Loads saved files and previously imported mods from the browser's storage. Call once, before the game starts. */
	public static function init(onDone:Void->Void):Void
	{
		dbOpen(function(opened:Dynamic)
		{
			db = opened;
			if (db == null) return onDone(); // storage unavailable (private mode?): mods still work for this session

			dbGetAll('zips', function(zips:Array<{key:String, value:Dynamic}>)
			{
				var queue = zips.copy();
				function nextZip():Void
				{
					if (queue.length == 0)
					{
						dbGetAll('files', function(saved:Array<{key:String, value:Dynamic}>)
						{
							for (s in saved) setFile(s.key, Bytes.ofData(s.value));
							status(null);
							onDone();
						});
						return;
					}
					var z = queue.shift();
					try
					{
						var entries = [for (e in haxe.zip.Reader.readZip(new BytesInput(Bytes.ofData(z.value)))) e];
						// The stored key IS the mod folder name; mount it as such.
						mountZip(z.key, entries, status, _ -> nextZip());
					}
					catch (e:Dynamic)
					{
						trace('WebFS: stored mod ${z.key} is unreadable: $e');
						nextZip();
					}
				}
				nextZip();
			});
		});
	}

	// ---------------------------------------------------------------- IndexedDB glue

	static function dbOpen(cb:Dynamic->Void):Void
	{
		try
		{
			var req:Dynamic = js.Syntax.code("indexedDB.open('psych_vfs', 1)");
			req.onupgradeneeded = function()
			{
				var d:Dynamic = req.result;
				d.createObjectStore('zips');
				d.createObjectStore('files');
			};
			req.onsuccess = function() cb(req.result);
			req.onerror = function() cb(null);
		}
		catch (e:Dynamic) cb(null);
	}

	static function dbGetAll(store:String, cb:Array<{key:String, value:Dynamic}>->Void):Void
	{
		var out:Array<{key:String, value:Dynamic}> = [];
		try
		{
			var req:Dynamic = db.transaction(store, 'readonly').objectStore(store).openCursor();
			req.onsuccess = function()
			{
				var cursor:Dynamic = req.result;
				if (cursor == null) return cb(out);
				out.push({key: cursor.key, value: cursor.value});
				js.Syntax.code("{0}.continue()", cursor);
			};
			req.onerror = function() cb(out);
		}
		catch (e:Dynamic) cb(out);
	}

	static function dbPut(store:String, key:String, value:Dynamic):Void
	{
		if (db == null) return;
		try db.transaction(store, 'readwrite').objectStore(store).put(value, key)
		catch (e:Dynamic) trace('WebFS: could not store $key: $e');
	}

	static function dbDelete(store:String, key:String):Void
	{
		if (db == null) return;
		try db.transaction(store, 'readwrite').objectStore(store).delete(key)
		catch (e:Dynamic) {}
	}
}
#end
