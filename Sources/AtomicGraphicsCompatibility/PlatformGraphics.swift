// Keep the platform-facing geometry names available without exporting both sets of CG types.
#if canImport(CoreGraphics)
@_exported import CoreGraphics
#else
@_exported import AtomicGraphics
#endif
