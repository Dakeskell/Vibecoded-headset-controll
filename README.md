# H3 Control

App Android no oficial para controlar los auriculares **QCY H3 (BH23H3A)** por Bluetooth LE,
sin la app de QCY: modos de cancelación de ruido (interior, transporte, ruidoso, anti-viento,
adaptativo, transparencia, con intensidad), presets del ecualizador (incluye "Bajos potentes"),
modo juego y batería.

El H3 usa Jieli RCSP sobre BLE (servicio `0000a002`, escritura `00000001`, notificaciones
`00000002`), no el protocolo de los MeloBuds. Por eso OpenQCY y PairFree no lo reconocen.

## Compilar (sin instalar nada en el teléfono)

1. Crea un repositorio en GitHub y sube esta carpeta (rama `main`).
2. En la pestaña **Actions** se ejecuta *Build APK* (o lánzalo con *Run workflow*).
3. Descarga `H3Control.apk` desde **Releases → latest** (o desde el artefacto del workflow) e instálalo.

Desde Termux:

```bash
pkg install git
cd h3control
git init -b main && git add -A && git commit -m "H3 Control"
git remote add origin https://github.com/TU_USUARIO/h3control.git
git push -u origin main      # pide usuario y un token personal de GitHub como contraseña
```

## Uso

1. Empareja los H3 en los ajustes de Bluetooth de Android.
2. Cierra la app oficial de QCY (solo una app puede tener el canal de control).
3. Abre H3 Control, concede los permisos y toca el dispositivo `QCY H3…` de la lista.
   Si no aparece, activa "Mostrar todos los dispositivos BLE".

Si algo no responde, abre el **Registro** (icono de arriba), toca *Copiar* y pega el texto.

## Qué está verificado y qué no

- Documentado por varios proyectos y probado en hardware por ellos: trama RCSP, handshake,
  cambio de modo ANC, modo juego.
- **Experimental:** presets del ecualizador (se envía la selección corta `22 <id> 00 00`, como en
  otros QCY; en el H3 no está confirmado) y la lectura de batería (se muestra mejor esfuerzo).
- Esta app solo envía una lista cerrada de comandos. No hay reset, reinicio, desemparejado
  ni actualización de firmware, y no deben añadirse.

## Créditos

Protocolo basado en la documentación pública de la comunidad: h3-control (tsnery), open-qcy
(feapolina), qcy-menubar (lucianothesilva), qcy-h3-controller-zh (zhang-jh-1), fucy (sanicxt) y
qcy-melobuds-n50-protocol (victormrreis). Esqueleto Android/CI tomado de OpenQCY (MIT, httpkiwi).
No afiliado a QCY. Úsala bajo tu responsabilidad.

Licencia: MIT (ver `LICENSE`).
