#if ContainerRuntimeAppleContainer
  import Testing

  @testable import AgentIsolationAppleContainerRuntime

  @Suite("Open file pressure")
  struct OpenFilePressureTests {
    @Test("Guests are asked to forget files once half of the Mac's limit is used")
    func threshold() {
      #expect(!OpenFilePressure.isHigh(open: 61_440, limit: 122_880))
      #expect(OpenFilePressure.isHigh(open: 61_441, limit: 122_880))
      #expect(!OpenFilePressure.isHigh(open: 1, limit: 0))
    }
  }
#endif
