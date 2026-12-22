# Phone mount

Printable mount for an iPhone 16 Pro on a Waveshare JetBot AI Kit. The current
version is [A09B](A09B/README.md). It has not been printed or load-tested:
print the test plate first, and try it with a dummy weight before a phone.

| File | Use |
| --- | --- |
| `A09B/ARCO/A09B_ARCO_Test.3mf` | Fit test, print this first |
| `A09B/ARCO/A09B_ARCO_OnePlate.3mf` | All eight parts, sliced for a Phrozen ARCO |
| `A09B/*.step`, `A09B/*.stl` | Individual parts |
| `A09B/build.py` | Parametric source, run with FreeCAD's Python |

`build.py` checks the mount against Waveshare's vehicle CAD, which is not
redistributed here. Download it from the
[JetBot AI Kit wiki](https://www.waveshare.com/wiki/JetBot_AI_Kit)
([archive](https://files.waveshare.com/upload/4/49/Jetbot_3D_Drawing.zip)) and
put it next to the script as `jetbot.STEP`.
