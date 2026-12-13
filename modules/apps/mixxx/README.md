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

## Instalación

Home Manager copia ambos archivos a:

```
~/.local/share/mixxx/controllers/
  Numark MixTrack Pro (fixed).midi.xml
  Numark-Mixtrack-Pro-fixed-scripts.js
```

Luego, en Mixxx: **Preferences → Controllers**, elegir
**“Numark MixTrack Pro (fixed)”** y reiniciar Mixxx si estaba abierto.

El mapping original queda intacto; si algo del fix no sirve, se puede volver a
seleccionar el de fábrica.
