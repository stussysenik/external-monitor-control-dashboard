# config.nims — Nim build configuration for the monitor control plumbing layer
#
# Builds a dynamic library (libmonitor_control_nim.dylib) that Swift can link against.
# The library exports C-compatible symbols via {.exportc, dynlib.}.

switch("app", "lib")
switch("out", "libmonitor_control_nim.dylib")
switch("threads", "on")
switch("opt", "speed")
switch("gc", "refc")
switch("mm", "atomicArc")

# Link against the C bridge library
switch("passL", "-L../bridge -lddc_ci")
switch("passL", "-framework IOKit")
switch("passL", "-framework CoreGraphics")

# C compiler flags
switch("passC", "-I../bridge")

# Enable C interop
switch("cincludes", "../bridge")
