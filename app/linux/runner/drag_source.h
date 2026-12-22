#ifndef RUNNER_DRAG_SOURCE_H_
#define RUNNER_DRAG_SOURCE_H_

#include <flutter_linux/flutter_linux.h>

// Trascinamento di file locali dall'app verso altri programmi (canale "it.homelhub/drag").
void drag_source_register(FlView* view);

#endif  // RUNNER_DRAG_SOURCE_H_
