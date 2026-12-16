-- Stage en Lua (plantilla)
-- Guardalo como  mods/<tu mod>/stages/<nombre del stage>.lua
-- El motor lo carga solo cuando el stage de la cancion se llama igual que el archivo
-- (ver `curStage`). Los personajes, camaras y posiciones se definen en el JSON del stage
-- (mods/<tu mod>/stages/<nombre>.json); aqui solo se crean los objetos y efectos.
--
-- Orden de capas: addLuaSprite(tag, false) va DETRAS de los personajes, addLuaSprite(tag, true) va DELANTE.

local stageSprites = {} -- tags creadas por este script, para limpiar y animar sin repetir codigo

-- Crea un sprite estatico y lo registra. Devuelve la tag (o nil si ya existia).
local function addStatic(tag, image, x, y, scrollX, scrollY, front)
	if luaSpriteExists(tag) then return nil end

	makeLuaSprite(tag, image, x, y)
	setScrollFactor(tag, scrollX or 1, scrollY or scrollX or 1)
	addLuaSprite(tag, front == true)
	stageSprites[#stageSprites + 1] = tag
	return tag
end

function onCreate()
	-- Zoom base de la camara para este stage (tambien se puede poner en el JSON con "defaultZoom")
	setProperty('defaultCamZoom', 0.9)

	-- Fondo y suelo. Estas dos imagenes salen del juego base (images/stageback.png, images/stagefront.png);
	-- cambialas por las tuyas en mods/<tu mod>/images/
	addStatic('stageBack', 'stageback', -600, -200, 0.9)
	addStatic('stageFront', 'stagefront', -650, 600, 0.9)
	if luaSpriteExists('stageFront') then
		scaleObject('stageFront', 1.1, 1.1)
	end

	-- Decoracion extra que se omite en "Low Quality" para ahorrar rendimiento (importante en movil / web)
	if not lowQuality then
		addStatic('stageLight', 'stage_light', -125, -100, 1.1, 1.1, true)
		if luaSpriteExists('stageLight') then
			setProperty('stageLight.alpha', 0.6)
			setBlendMode('stageLight', 'add')
		end
	end

	-- Precarga lo que vayas a usar luego en medio de la cancion para evitar tirones
	-- precacheImage('mi_efecto')
	-- precacheSound('mi_sonido')
end

function onCreatePost()
	-- Aqui ya existen boyfriend, dad y gf: sirve para colocar cosas respecto a ellos
	-- o para cambiar el color/alpha de los personajes (setProperty('boyfriend.color', getColorFromHex('AAAAAA')))
end

function onBeatHit()
	-- Ejemplo de "rebote" en cada beat, solo si el sprite existe y no estamos en low quality
	-- if not lowQuality and luaSpriteExists('stageLight') and curBeat % 2 == 0 then
	-- 	setProperty('stageLight.alpha', 0.9)
	-- 	doTweenAlpha('stageLightFade', 'stageLight', 0.6, crochet / 1000 * 2, 'quadOut')
	-- end
end

function onEvent(name, value1, value2, strumTime)
	-- Reacciona a eventos del chart. Siempre compara el nombre exacto del evento.
	-- if name == 'Mi Evento' then ... end
end

function onDestroy()
	-- Las tags de makeLuaSprite se limpian solas al salir de PlayState, pero si quieres quitar algo
	-- antes (por ejemplo al cerrar este script con close()), hazlo aqui:
	for i = 1, #stageSprites do
		if luaSpriteExists(stageSprites[i]) then
			removeLuaSprite(stageSprites[i], true)
		end
	end
	stageSprites = {}
end
