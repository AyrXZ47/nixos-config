# Numark Mixtrack Pro — mapping corregido

Derivado del mapping incluido en **Mixxx 2.5.6**
(`share/mixxx/controllers/Numark Mixtrack Pro.midi.xml` y
`Numark-Mixtrack-Pro-scripts.js`), licencia GPL-2.0-or-later (la del mapping
original de Mixxx).

## Qué corrige

`Numark-Mixtrack-Pro-scripts.js:223` llamaba:

```js
var id = engine.beginTimer(120, NumarkMixTrackPro.doFlash(ndx, veces));
```

`engine.beginTimer` espera una **función**, pero ahí recibía el resultado de
`doFlash(...)` (undefined). Eso producía en bucle:

```
Invalid timer callback provided to engine.beginTimer
```

y el diálogo `MixxxControl(s) not found`. No es un problema de hardware.

La corrección pasa un callback real:

```js
var id = engine.beginTimer(120, function () {
    NumarkMixTrackPro.doFlash(ndx, veces);
});
```

También se reemplazaron los controles eliminados de Mixxx 1.x que causaban
`invalid MixxxControl [Channel1], flanger` / `[Channel2], flanger`:

- Botón Effect de cada deck: togglea `[EffectRack1_EffectUnitN] group_[ChannelN]_enable`
  (led incluido). Cargá el efecto en EffectUnit 1 para deck 1 y EffectUnit 2
  para deck 2; si querés Flanger, ponelo en el slot 1 de cada unidad.
- Los dos knobs de efecto de cada deck controlan `parameter1` y `parameter2`
  (`Depth`/`Delay` de Flanger) del slot 1 de su EffectUnit.
- `Delete + Effect` (brake) usa velocidad fija `1` en vez de leer el viejo
  `[Flanger] lfoDelay`.

## Instalación

Home Manager copia ambos archivos a:

```
~/.mixxx/controllers/
  Numark MixTrack Pro (fixed).midi.xml
  Numark-Mixtrack-Pro-fixed-scripts.js
```

Esa es la carpeta que Mixxx 2.5 lee en Linux (`~/.local/share/...` no la
escanea; por eso el primer intento seguía cargando el mapping de fábrica).

Luego, en Mixxx: **Preferences → Controllers**, elegir
**“Numark MixTrack Pro (fixed)”** y reiniciar Mixxx si estaba abierto.

El mapping original queda intacto; si algo del fix no sirve, se puede volver a
seleccionar el de fábrica.
