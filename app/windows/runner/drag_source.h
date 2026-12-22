#ifndef RUNNER_DRAG_SOURCE_H_
#define RUNNER_DRAG_SOURCE_H_

#include <flutter/flutter_engine.h>
#include <windows.h>

// Trascinamento dei file remoti verso Esplora file (canale "it.homelhub/drag"). Sono file
// "virtuali": i dati si scaricano solo quando la destinazione li legge. Richiede OleInitialize.
void DragSourceRegister(flutter::FlutterEngine* engine, HWND view);

// Da chiamare prima di distruggere il motore: sblocca le letture in attesa.
void DragSourceShutdown();

#endif  // RUNNER_DRAG_SOURCE_H_
