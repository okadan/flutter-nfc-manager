import CoreNFC
import Flutter

public class NfcManagerPlugin: NSObject, FlutterPlugin, HostApiPigeon {
  private let flutterApi: FlutterApiPigeon
  private var shouldRestartPollingAfterRead: Bool = false
  private var tagPollingGeneration: UInt64 = 0
  private var tagSession: NFCTagReaderSession? = nil
  private var vasSession: NFCVASReaderSession? = nil
  private var cachedTags: [String : NFCNDEFTag] = [:]

  public static func register(with registrar: FlutterPluginRegistrar) {
    HostApiPigeonSetup.setUp(binaryMessenger: registrar.messenger(), api: NfcManagerPlugin(binaryMessenger: registrar.messenger()))
  }

  private init(binaryMessenger: FlutterBinaryMessenger) {
    flutterApi = FlutterApiPigeon(binaryMessenger: binaryMessenger)
  }

  func tagSessionReadingAvailable() throws -> Bool {
    return NFCTagReaderSession.readingAvailable
  }

  func tagSessionBegin(pollingOptions: [PollingOptionPigeon], alertMessage: String?, invalidateAfterFirstRead: Bool) throws {
    if tagSession != nil || vasSession != nil {
      throw FlutterError(code: "session_already_exists", message: "Multiple sessions cannot be active at the same time.", details: nil)
    }
    tagSession = NFCTagReaderSession(pollingOption: convert(pollingOptions), delegate: self)
    if let alertMessage = alertMessage {
      tagSession?.alertMessage = alertMessage
    }
    // This option controls polling restarts; it does not invalidate the session.
    shouldRestartPollingAfterRead = !invalidateAfterFirstRead
    tagSession?.begin()
  }

  func tagSessionInvalidate(alertMessage: String?, errorMessage: String?) throws {
    guard let tagSession = tagSession else {
      throw FlutterError(code: "no_active_sessions", message: "Session is not active.", details: nil)
    }
    if let alertMessage = alertMessage {
      tagSession.alertMessage = alertMessage
    }
    if let errorMessage = errorMessage {
      tagSession.invalidate(errorMessage: errorMessage)
    } else {
      tagSession.invalidate()
    }
    self.tagSession = nil
    cachedTags.removeAll() // Consider when to remove the tag.
  }

  func tagSessionRestartPolling() throws {
    guard let tagSession = tagSession else {
      throw FlutterError(code: "no_active_sessions", message: "Session is not active.", details: nil)
    }
    restartTagPolling(tagSession)
  }

  private func restartTagPolling(_ session: NFCTagReaderSession) {
    guard self.tagSession === session else { return }
    tagPollingGeneration &+= 1
    cachedTags.removeAll()
    session.restartPolling()
  }

  func tagSessionSetAlertMessage(alertMessage: String) throws {
    guard let tagSession = tagSession else {
      throw FlutterError(code: "no_active_sessions", message: "Session is not active.", details: nil)
    }
    tagSession.alertMessage = alertMessage
  }

  func vasSessionReadingAvailable() throws -> Bool {
    return NFCVASReaderSession.readingAvailable
  }

  func vasSessionBegin(configurations: [NfcVasCommandConfigurationPigeon], alertMessage: String?) throws {
    if vasSession != nil || tagSession != nil {
      throw FlutterError(code: "session_already_exists", message: "Multiple sessions cannot be active at the same time.", details: nil)
    }
    vasSession = NFCVASReaderSession(vasCommandConfigurations: configurations.map { convert($0) }, delegate: self, queue: nil)
    if let alertMessage = alertMessage {
      vasSession?.alertMessage = alertMessage
    }
    vasSession?.begin()
  }

  func vasSessionInvalidate(alertMessage: String?, errorMessage: String?) throws {
    guard let vasSession = vasSession else {
      throw FlutterError(code: "no_active_sessions", message: "Session is not active.", details: nil)
    }
    if let alertMessage = alertMessage {
      vasSession.alertMessage = alertMessage
    }
    if let errorMessage = errorMessage {
      vasSession.invalidate(errorMessage: errorMessage)
    } else {
      vasSession.invalidate()
    }
    self.vasSession = nil
  }

  func vasSessionSetAlertMessage(alertMessage: String) throws {
    guard let vasSession = vasSession else {
      throw FlutterError(code: "no_active_sessions", message: "Session is not active.", details: nil)
    }
    vasSession.alertMessage = alertMessage
  }

  func ndefQueryNdefStatus(handle: String, completion: @escaping (Result<NdefQueryStatusPigeon, Error>) -> Void) {
    guard let tag = cachedTags[handle] else {
      completion(.failure(FlutterError(code: "tag_not_found", message: "You may have disable the session.", details: nil)))
      return
    }
    tag.queryNDEFStatus { status, capacity, error in
      if let error = error {
        completion(.failure(error))
        return
      }
      completion(.success(NdefQueryStatusPigeon(status: convert(status), capacity: Int64(capacity))))
    }
  }

  func ndefReadNdef(handle: String, completion: @escaping (Result<NdefMessagePigeon?, Error>) -> Void) {
    guard let tag = cachedTags[handle] else {
      completion(.failure(FlutterError(code: "tag_not_found", message: "You may have disable the session.", details: nil)))
      return
    }
    tag.readNDEF { message, error in
      if let error = error {
        completion(.failure(error))
        return
      }
      guard let message = message else {
        completion(.success(nil))
        return
      }
      completion(.success(convert(message)))
    }
  }

  func ndefWriteNdef(handle: String, message: NdefMessagePigeon, completion: @escaping (Result<Void, Error>) -> Void) {
    guard let tag = cachedTags[handle] else {
      completion(.failure(FlutterError(code: "tag_not_found", message: "You may have disable the session.", details: nil)))
      return
    }
    tag.writeNDEF(convert(message)) { error in
      if let error = error {
        completion(.failure(error))
        return
      }
      completion(.success(()))
    }
  }

  func ndefWriteLock(handle: String, completion: @escaping (Result<Void, Error>) -> Void) {
    guard let tag = cachedTags[handle] else {
      completion(.failure(FlutterError(code: "tag_not_found", message: "You may have disable the session.", details: nil)))
      return
    }
    tag.writeLock { error in
      if let error = error {
        completion(.failure(error))
        return
      }
      completion(.success(()))
    }
  }

  func feliCaPolling(handle: String, systemCode: FlutterStandardTypedData, requestCode: FeliCaPollingRequestCodePigeon, timeSlot: FeliCaPollingTimeSlotPigeon, completion: @escaping (Result<FeliCaPollingResponsePigeon, Error>) -> Void) {
    guard let tag = cachedTags[handle] as? NFCFeliCaTag else {
      completion(.failure(FlutterError(code: "tag_not_found", message: "You may have disable the session.", details: nil)))
      return
    }
    tag.polling(systemCode: systemCode.data, requestCode: convert(requestCode), timeSlot: convert(timeSlot)) { manufacturerParameter, requestData, error in
      if let error = error {
        completion(.failure(error))
        return
      }
      completion(.success(FeliCaPollingResponsePigeon(
        manufacturerParameter: FlutterStandardTypedData(bytes: manufacturerParameter),
        requestData: FlutterStandardTypedData(bytes: requestData)
      )))
    }
  }

  func feliCaRequestService(handle: String, nodeCodeList: [FlutterStandardTypedData], completion: @escaping (Result<[FlutterStandardTypedData], Error>) -> Void) {
    guard let tag = cachedTags[handle] as? NFCFeliCaTag else {
      completion(.failure(FlutterError(code: "tag_not_found", message: "You may have disable the session.", details: nil)))
      return
    }
    tag.requestService(nodeCodeList: nodeCodeList.map { $0.data }) { nodeCodeList, error in
      if let error = error {
        completion(.failure(error))
        return
      }
      completion(.success(nodeCodeList.map { FlutterStandardTypedData(bytes: $0) }))
    }
  }

  func feliCaRequestResponse(handle: String, completion: @escaping (Result<Int64, Error>) -> Void) {
    guard let tag = cachedTags[handle] as? NFCFeliCaTag else {
      completion(.failure(FlutterError(code: "tag_not_found", message: "You may have disable the session.", details: nil)))
      return
    }
    tag.requestResponse { mode, error in
      if let error = error {
        completion(.failure(error))
        return
      }
      completion(.success(Int64(mode)))
    }
  }

  func feliCaReadWithoutEncryption(handle: String, serviceCodeList: [FlutterStandardTypedData], blockList: [FlutterStandardTypedData], completion: @escaping (Result<FeliCaReadWithoutEncryptionResponsePigeon, Error>) -> Void) {
    guard let tag = cachedTags[handle] as? NFCFeliCaTag else {
      completion(.failure(FlutterError(code: "tag_not_found", message: "You may have disable the session.", details: nil)))
      return
    }
    tag.readWithoutEncryption(serviceCodeList: serviceCodeList.map { $0.data }, blockList: blockList.map { $0.data }) { statusFlag1, statusFlag2, blockData, error in
      if let error = error {
        completion(.failure(error))
        return
      }
      completion(.success(FeliCaReadWithoutEncryptionResponsePigeon(
        statusFlag1: Int64(statusFlag1),
        statusFlag2: Int64(statusFlag2),
        blockData: blockData.map { FlutterStandardTypedData(bytes: $0) }
      )))
    }
  }

  func feliCaWriteWithoutEncryption(handle: String, serviceCodeList: [FlutterStandardTypedData], blockList: [FlutterStandardTypedData], blockData: [FlutterStandardTypedData], completion: @escaping (Result<FeliCaStatusFlagPigeon, Error>) -> Void) {
    guard let tag = cachedTags[handle] as? NFCFeliCaTag else {
      completion(.failure(FlutterError(code: "tag_not_found", message: "You may have disable the session.", details: nil)))
      return
    }
    tag.writeWithoutEncryption(serviceCodeList: serviceCodeList.map { $0.data }, blockList: blockList.map { $0.data }, blockData: blockData.map { $0.data }) { statusFlag1, statusFlag2, error in
      if let error = error {
        completion(.failure(error))
        return
      }
      completion(.success(FeliCaStatusFlagPigeon(
        statusFlag1: Int64(statusFlag1),
        statusFlag2: Int64(statusFlag2)
      )))
    }
  }

  func feliCaRequestSystemCode(handle: String, completion: @escaping (Result<[FlutterStandardTypedData], Error>) -> Void) {
    guard let tag = cachedTags[handle] as? NFCFeliCaTag else {
      completion(.failure(FlutterError(code: "tag_not_found", message: "You may have disable the session.", details: nil)))
      return
    }
    tag.requestSystemCode() { systemCodeList, error in
      if let error = error {
        completion(.failure(error))
        return
      }
      completion(.success(systemCodeList.map { FlutterStandardTypedData(bytes: $0) }))
    }
  }

  func feliCaRequestServiceV2(handle: String, nodeCodeList: [FlutterStandardTypedData], completion: @escaping (Result<FeliCaRequestServiceV2ResponsePigeon, Error>) -> Void) {
    guard let tag = cachedTags[handle] as? NFCFeliCaTag else {
      completion(.failure(FlutterError(code: "tag_not_found", message: "You may have disable the session.", details: nil)))
      return
    }
    tag.requestServiceV2(nodeCodeList: nodeCodeList.map { $0.data }) { statusFlag1, statusFlag2, encryptionIdentifier, nodeKeyVersionListAes, nodeKeyVersionListDes, error in
      if let error = error {
        completion(.failure(error))
        return
      }
      completion(.success(FeliCaRequestServiceV2ResponsePigeon(
        statusFlag1: Int64(statusFlag1),
        statusFlag2: Int64(statusFlag2),
        encryptionIdentifier: Int64(encryptionIdentifier.rawValue),
        nodeKeyVersionListAES: nodeKeyVersionListAes.map { FlutterStandardTypedData(bytes: $0) },
        nodeKeyVersionListDES: nodeKeyVersionListDes.map { FlutterStandardTypedData(bytes: $0) }
      )))
    }
  }

  func feliCaRequestSpecificationVersion(handle: String, completion: @escaping (Result<FeliCaRequestSpecificationVersionResponsePigeon, Error>) -> Void) {
    guard let tag = cachedTags[handle] as? NFCFeliCaTag else {
      completion(.failure(FlutterError(code: "tag_not_found", message: "You may have disable the session.", details: nil)))
      return
    }
    tag.requestSpecificationVersion() { statusFlag1, statusFlag2, basicVersion, optionVersion, error in
      if let error = error {
        completion(.failure(error))
        return
      }
      completion(.success(FeliCaRequestSpecificationVersionResponsePigeon(
        statusFlag1: Int64(statusFlag1),
        statusFlag2: Int64(statusFlag2),
        basicVersion: FlutterStandardTypedData(bytes: basicVersion),
        optionVersion: FlutterStandardTypedData(bytes: optionVersion)
      )))
    }
  }

  func feliCaResetMode(handle: String, completion: @escaping (Result<FeliCaStatusFlagPigeon, Error>) -> Void) {
    guard let tag = cachedTags[handle] as? NFCFeliCaTag else {
      completion(.failure(FlutterError(code: "tag_not_found", message: "You may have disable the session.", details: nil)))
      return
    }
    tag.resetMode() { statusFlag1, statusFlag2, error in
      if let error = error {
        completion(.failure(error))
        return
      }
      completion(.success(FeliCaStatusFlagPigeon(
        statusFlag1: Int64(statusFlag1),
        statusFlag2: Int64(statusFlag2)
      )))
    }
  }

  func feliCaSendFeliCaCommand(handle: String, commandPacket: FlutterStandardTypedData, completion: @escaping (Result<FlutterStandardTypedData, Error>) -> Void) {
    guard let tag = cachedTags[handle] as? NFCFeliCaTag else {
      completion(.failure(FlutterError(code: "tag_not_found", message: "You may have disable the session.", details: nil)))
      return
    }
    tag.sendFeliCaCommand(commandPacket: commandPacket.data) { data, error in
      if let error = error {
        completion(.failure(error))
        return
      }
      completion(.success(FlutterStandardTypedData(bytes: data)))
    }
  }

  func miFareSendMiFareCommand(handle: String, commandPacket: FlutterStandardTypedData, completion: @escaping (Result<FlutterStandardTypedData, Error>) -> Void) {
    guard let tag = cachedTags[handle] as? NFCMiFareTag else {
      completion(.failure(FlutterError(code: "tag_not_found", message: "You may have disable the session.", details: nil)))
      return
    }
    tag.sendMiFareCommand(commandPacket: commandPacket.data) { data, error in
      if let error = error {
        completion(.failure(error))
        return
      }
      completion(.success(FlutterStandardTypedData(bytes: data)))
    }
  }

  func miFareSendMiFareISO7816Command(handle: String, apdu: Iso7816ApduPigeon, completion: @escaping (Result<Iso7816ResponseApduPigeon, Error>) -> Void) {
    guard let tag = cachedTags[handle] as? NFCMiFareTag else {
      completion(.failure(FlutterError(code: "tag_not_found", message: "You may have disable the session.", details: nil)))
      return
    }
    guard let apdu = validatedApdu(apdu, completion: completion) else { return }
    tag.sendMiFareISO7816Command(apdu) { payload, statusWord1, statusWord2, error in
      if let error = error {
        completion(.failure(error))
        return
      }
      completion(.success(Iso7816ResponseApduPigeon(
        payload: FlutterStandardTypedData(bytes: payload),
        statusWord1: Int64(statusWord1),
        statusWord2: Int64(statusWord2)
      )))
    }
  }

  func miFareSendMiFareISO7816CommandRaw(handle: String, data: FlutterStandardTypedData, completion: @escaping (Result<Iso7816ResponseApduPigeon, Error>) -> Void) {
    guard let tag = cachedTags[handle] as? NFCMiFareTag else {
      completion(.failure(FlutterError(code: "tag_not_found", message: "You may have disable the session.", details: nil)))
      return
    }
    guard let apdu = validatedApdu(data, completion: completion) else { return }
    tag.sendMiFareISO7816Command(apdu) { payload, statusWord1, statusWord2, error in
      if let error = error {
        completion(.failure(error))
        return
      }
      completion(.success(Iso7816ResponseApduPigeon(
        payload: FlutterStandardTypedData(bytes: payload),
        statusWord1: Int64(statusWord1),
        statusWord2: Int64(statusWord2)
      )))
    }
  }

  func iso7816SendCommand(handle: String, apdu: Iso7816ApduPigeon, completion: @escaping (Result<Iso7816ResponseApduPigeon, Error>) -> Void) {
    guard let tag = cachedTags[handle] as? NFCISO7816Tag else {
      completion(.failure(FlutterError(code: "tag_not_found", message: "You may have disable the session.", details: nil)))
      return
    }
    guard let apdu = validatedApdu(apdu, completion: completion) else { return }
    tag.sendCommand(apdu: apdu) { payload, statusWord1, statusWord2, error in
      if let error = error {
        completion(.failure(error))
        return
      }
      completion(.success(Iso7816ResponseApduPigeon(
        payload: FlutterStandardTypedData(bytes: payload),
        statusWord1: Int64(statusWord1),
        statusWord2: Int64(statusWord2)
      )))
    }
  }

  func iso7816SendCommandRaw(handle: String, data: FlutterStandardTypedData, completion: @escaping (Result<Iso7816ResponseApduPigeon, Error>) -> Void) {
    guard let tag = cachedTags[handle] as? NFCISO7816Tag else {
      completion(.failure(FlutterError(code: "tag_not_found", message: "You may have disable the session.", details: nil)))
      return
    }
    guard let apdu = validatedApdu(data, completion: completion) else { return }
    tag.sendCommand(apdu: apdu) { payload, statusWord1, statusWord2, error in
      if let error = error {
        completion(.failure(error))
        return
      }
      completion(.success(Iso7816ResponseApduPigeon(
        payload: FlutterStandardTypedData(bytes: payload),
        statusWord1: Int64(statusWord1),
        statusWord2: Int64(statusWord2)
      )))
    }
  }

  func iso15693StayQuiet(handle: String, completion: @escaping (Result<Void, Error>) -> Void) {
    guard let tag = cachedTags[handle] as? NFCISO15693Tag else {
      completion(.failure(FlutterError(code: "tag_not_found", message: "You may have disable the session.", details: nil)))
      return
    }
    tag.stayQuiet() { error in
      if let error = error {
        completion(.failure(error))
        return
      }
      completion(.success(()))
    }
  }

  func iso15693ReadSingleBlock(handle: String, requestFlags: [Iso15693RequestFlagPigeon], blockNumber: Int64, completion: @escaping (Result<FlutterStandardTypedData, Error>) -> Void) {
    guard let tag = cachedTags[handle] as? NFCISO15693Tag else {
      completion(.failure(FlutterError(code: "tag_not_found", message: "You may have disable the session.", details: nil)))
      return
    }
    guard let blockNumber = validatedUInt8(blockNumber, name: "blockNumber", completion: completion) else { return }
    tag.readSingleBlock(requestFlags: convert(requestFlags), blockNumber: blockNumber) { dataBlock, error in
      if let error = error {
        completion(.failure(error))
        return
      }
      completion(.success(FlutterStandardTypedData(bytes: dataBlock)))
    }
  }

  func iso15693WriteSingleBlock(handle: String, requestFlags: [Iso15693RequestFlagPigeon], blockNumber: Int64, dataBlock: FlutterStandardTypedData, completion: @escaping (Result<Void, Error>) -> Void) {
    guard let tag = cachedTags[handle] as? NFCISO15693Tag else {
      completion(.failure(FlutterError(code: "tag_not_found", message: "You may have disable the session.", details: nil)))
      return
    }
    guard let blockNumber = validatedUInt8(blockNumber, name: "blockNumber", completion: completion) else { return }
    tag.writeSingleBlock(requestFlags: convert(requestFlags), blockNumber: blockNumber, dataBlock: dataBlock.data) { error in
      if let error = error {
        completion(.failure(error))
        return
      }
      completion(.success(()))
    }
  }

  func iso15693ExtendedWriteSingleBlock(handle: String, requestFlags: [Iso15693RequestFlagPigeon], blockNumber: Int64, dataBlock: FlutterStandardTypedData, completion: @escaping (Result<Void, Error>) -> Void) {
    guard let tag = cachedTags[handle] as? NFCISO15693Tag else {
      completion(.failure(FlutterError(code: "tag_not_found", message: "You may have disable the session.", details: nil)))
      return
    }
    tag.extendedWriteSingleBlock(requestFlags: convert(requestFlags), blockNumber: Int(blockNumber), dataBlock: dataBlock.data) { error in
      if let error = error {
        completion(.failure(error))
        return
      }
      completion(.success(()))
    }
  }

  func iso15693LockBlock(handle: String, requestFlags: [Iso15693RequestFlagPigeon], blockNumber: Int64, completion: @escaping (Result<Void, Error>) -> Void) {
    guard let tag = cachedTags[handle] as? NFCISO15693Tag else {
      completion(.failure(FlutterError(code: "tag_not_found", message: "You may have disable the session.", details: nil)))
      return
    }
    guard let blockNumber = validatedUInt8(blockNumber, name: "blockNumber", completion: completion) else { return }
    tag.lockBlock(requestFlags: convert(requestFlags), blockNumber: blockNumber) { error in
      if let error = error {
        completion(.failure(error))
        return
      }
      completion(.success(()))
    }
  }

  func iso15693ReadMultipleBlocks(handle: String, requestFlags: [Iso15693RequestFlagPigeon], blockNumber: Int64, numberOfBlocks: Int64, completion: @escaping (Result<[FlutterStandardTypedData], Error>) -> Void) {
    guard let tag = cachedTags[handle] as? NFCISO15693Tag else {
      completion(.failure(FlutterError(code: "tag_not_found", message: "You may have disable the session.", details: nil)))
      return
    }
    tag.readMultipleBlocks(requestFlags: convert(requestFlags), blockRange: convert(blockNumber, numberOfBlocks)) { dataBlocks, error in
      if let error = error {
        completion(.failure(error))
        return
      }
      completion(.success(dataBlocks.map { FlutterStandardTypedData(bytes: $0) }))
    }
  }

  func iso15693ExtendedReadMultipleBlocks(handle: String, requestFlags: [Iso15693RequestFlagPigeon], blockNumber: Int64, numberOfBlocks: Int64, completion: @escaping (Result<[FlutterStandardTypedData], Error>) -> Void) {
    guard let tag = cachedTags[handle] as? NFCISO15693Tag else {
      completion(.failure(FlutterError(code: "tag_not_found", message: "You may have disable the session.", details: nil)))
      return
    }
    tag.extendedReadMultipleBlocks(requestFlags: convert(requestFlags), blockRange: convert(blockNumber, numberOfBlocks)) { dataBlocks, error in
      if let error = error {
        completion(.failure(error))
        return
      }
      completion(.success(dataBlocks.map { FlutterStandardTypedData(bytes: $0) }))
    }
  }

  func iso15693WriteMultipleBlocks(handle: String, requestFlags: [Iso15693RequestFlagPigeon], blockNumber: Int64, numberOfBlocks: Int64, dataBlocks: [FlutterStandardTypedData], completion: @escaping (Result<Void, Error>) -> Void) {
    guard let tag = cachedTags[handle] as? NFCISO15693Tag else {
      completion(.failure(FlutterError(code: "tag_not_found", message: "You may have disable the session.", details: nil)))
      return
    }
    tag.writeMultipleBlocks(requestFlags: convert(requestFlags), blockRange: convert(blockNumber, numberOfBlocks), dataBlocks: dataBlocks.map { $0.data }) { error in
      if let error = error {
        completion(.failure(error))
        return
      }
      completion(.success(()))
    }
  }

  func iso15693ExtendedWriteMultipleBlocks(handle: String, requestFlags: [Iso15693RequestFlagPigeon], blockNumber: Int64, numberOfBlocks: Int64, dataBlocks: [FlutterStandardTypedData], completion: @escaping (Result<Void, Error>) -> Void) {
    guard let tag = cachedTags[handle] as? NFCISO15693Tag else {
      completion(.failure(FlutterError(code: "tag_not_found", message: "You may have disable the session.", details: nil)))
      return
    }
    tag.extendedWriteMultipleBlocks(requestFlags: convert(requestFlags), blockRange: convert(blockNumber, numberOfBlocks), dataBlocks: dataBlocks.map { $0.data }) { error in
      if let error = error {
        completion(.failure(error))
        return
      }
      completion(.success(()))
    }
  }

  func iso15693Select(handle: String, requestFlags: [Iso15693RequestFlagPigeon], completion: @escaping (Result<Void, Error>) -> Void) {
    guard let tag = cachedTags[handle] as? NFCISO15693Tag else {
      completion(.failure(FlutterError(code: "tag_not_found", message: "You may have disable the session.", details: nil)))
      return
    }
    tag.select(requestFlags: convert(requestFlags)) { error in
      if let error = error {
        completion(.failure(error))
        return
      }
      completion(.success(()))
    }
  }

  func iso15693ResetToReady(handle: String, requestFlags: [Iso15693RequestFlagPigeon], completion: @escaping (Result<Void, Error>) -> Void) {
    guard let tag = cachedTags[handle] as? NFCISO15693Tag else {
      completion(.failure(FlutterError(code: "tag_not_found", message: "You may have disable the session.", details: nil)))
      return
    }
    tag.resetToReady(requestFlags: convert(requestFlags)) { error in
      if let error = error {
        completion(.failure(error))
        return
      }
      completion(.success(()))
    }
  }

  func iso15693WriteAfi(handle: String, requestFlags: [Iso15693RequestFlagPigeon], afi: Int64, completion: @escaping (Result<Void, Error>) -> Void) {
    guard let tag = cachedTags[handle] as? NFCISO15693Tag else {
      completion(.failure(FlutterError(code: "tag_not_found", message: "You may have disable the session.", details: nil)))
      return
    }
    guard let afi = validatedUInt8(afi, name: "afi", completion: completion) else { return }
    tag.writeAFI(requestFlags: convert(requestFlags), afi: afi) { error in
      if let error = error {
        completion(.failure(error))
        return
      }
      completion(.success(()))
    }
  }

  func iso15693LockAfi(handle: String, requestFlags: [Iso15693RequestFlagPigeon], completion: @escaping (Result<Void, Error>) -> Void) {
    guard let tag = cachedTags[handle] as? NFCISO15693Tag else {
      completion(.failure(FlutterError(code: "tag_not_found", message: "You may have disable the session.", details: nil)))
      return
    }
    tag.lockAFI(requestFlags: convert(requestFlags)) { error in
      if let error = error {
        completion(.failure(error))
        return
      }
      completion(.success(()))
    }
  }

  func iso15693WriteDsfId(handle: String, requestFlags: [Iso15693RequestFlagPigeon], dsfId: Int64, completion: @escaping (Result<Void, Error>) -> Void) {
    guard let tag = cachedTags[handle] as? NFCISO15693Tag else {
      completion(.failure(FlutterError(code: "tag_not_found", message: "You may have disable the session.", details: nil)))
      return
    }
    guard let dsfId = validatedUInt8(dsfId, name: "dsfId", completion: completion) else { return }
    tag.writeDSFID(requestFlags: convert(requestFlags), dsfid: dsfId) { error in
      if let error = error {
        completion(.failure(error))
        return
      }
      completion(.success(()))
    }
  }

  func iso15693LockDsfId(handle: String, requestFlags: [Iso15693RequestFlagPigeon], completion: @escaping (Result<Void, Error>) -> Void) {
    guard let tag = cachedTags[handle] as? NFCISO15693Tag else {
      completion(.failure(FlutterError(code: "tag_not_found", message: "You may have disable the session.", details: nil)))
      return
    }
    tag.lockDFSID(requestFlags: convert(requestFlags)) { error in
      if let error = error {
        completion(.failure(error))
        return
      }
      completion(.success(()))
    }
  }

  func iso15693GetSystemInfo(handle: String, requestFlags: [Iso15693RequestFlagPigeon], completion: @escaping (Result<Iso15693SystemInfoPigeon, Error>) -> Void) {
    guard let tag = cachedTags[handle] as? NFCISO15693Tag else {
      completion(.failure(FlutterError(code: "tag_not_found", message: "You may have disable the session.", details: nil)))
      return
    }
    tag.getSystemInfo(requestFlags: convert(requestFlags)) { dataStorageFormatIdentifier, applicationFamilyIdentifier, blockSize, totalBlocks, icReference, error in
      if let error = error {
        completion(.failure(error))
        return
      }
      completion(.success(Iso15693SystemInfoPigeon(
        dataStorageFormatIdentifier: Int64(dataStorageFormatIdentifier),
        applicationFamilyIdentifier: Int64(applicationFamilyIdentifier),
        blockSize: Int64(blockSize),
        totalBlocks: Int64(totalBlocks),
        icReference: Int64(icReference)
      )))
    }
  }

  func iso15693GetMultipleBlockSecurityStatus(handle: String, requestFlags: [Iso15693RequestFlagPigeon], blockNumber: Int64, numberOfBlocks: Int64, completion: @escaping (Result<[Int64], Error>) -> Void) {
    guard let tag = cachedTags[handle] as? NFCISO15693Tag else {
      completion(.failure(FlutterError(code: "tag_not_found", message: "You may have disable the session.", details: nil)))
      return
    }
    tag.getMultipleBlockSecurityStatus(requestFlags: convert(requestFlags), blockRange: convert(blockNumber, numberOfBlocks)) { status, error in
      if let error = error {
        completion(.failure(error))
        return
      }
      completion(.success(status.map { Int64(truncating: $0) }))
    }
  }

  func iso15693CustomCommand(handle: String, requestFlags: [Iso15693RequestFlagPigeon], customCommandCode: Int64, customRequestParameters: FlutterStandardTypedData, completion: @escaping (Result<FlutterStandardTypedData, Error>) -> Void) {
    guard let tag = cachedTags[handle] as? NFCISO15693Tag else {
      completion(.failure(FlutterError(code: "tag_not_found", message: "You may have disable the session.", details: nil)))
      return
    }
    tag.customCommand(requestFlags: convert(requestFlags), customCommandCode: Int(customCommandCode), customRequestParameters: customRequestParameters.data) { data, error in
      if let error = error {
        completion(.failure(error))
        return
      }
      completion(.success(FlutterStandardTypedData(bytes: data)))
    }
  }
}

extension NfcManagerPlugin: NFCTagReaderSessionDelegate {
  public func tagReaderSessionDidBecomeActive(_ session: NFCTagReaderSession) {
    DispatchQueue.main.sync {
      guard self.tagSession === session else { return }
      flutterApi.tagSessionDidBecomeActive { _ in /* no op */ }
    }
  }

  public func tagReaderSession(_ session: NFCTagReaderSession, didInvalidateWithError error: Error) {
    DispatchQueue.main.sync {
      guard self.tagSession === session else { return }
      self.tagSession = nil
      self.cachedTags.removeAll()
      let pigeonError = NfcReaderSessionErrorPigeon(
        code: convert((error as! NFCReaderError).code),
        message: error.localizedDescription
      )
      flutterApi.tagSessionDidInvalidateWithError(error: pigeonError) { _ in /* no op */ }
    }
  }

  public func tagReaderSession(_ session: NFCTagReaderSession, didDetect tags: [NFCTag]) {
    DispatchQueue.main.async {
      guard self.tagSession === session, let detectedTag = tags.first else { return }
      let pollingGeneration = self.tagPollingGeneration

      session.connect(to: detectedTag) { error in
        DispatchQueue.main.async {
          guard self.tagSession === session,
                self.tagPollingGeneration == pollingGeneration else { return }
          if let error = error {
            print(error)
            if self.shouldRestartPollingAfterRead {
              self.restartTagPolling(session)
            }
            return
          }

          convert(detectedTag) { tag, pigeon, error in
            DispatchQueue.main.async {
              guard self.tagSession === session,
                    self.tagPollingGeneration == pollingGeneration else { return }
              if let error = error {
                print(error)
              }
              guard error == nil, let pigeon = pigeon else {
                if self.shouldRestartPollingAfterRead {
                  self.restartTagPolling(session)
                }
                return
              }

              self.cachedTags[pigeon.handle] = tag
              self.flutterApi.tagSessionDidDetect(tag: pigeon) { result in
                DispatchQueue.main.async {
                  // A callback can stop the session, begin another one, or
                  // restart polling itself. Its late reply must not affect
                  // a newer session or polling cycle.
                  guard case .success = result,
                        self.tagSession === session,
                        self.tagPollingGeneration == pollingGeneration,
                        self.shouldRestartPollingAfterRead else { return }
                  self.restartTagPolling(session)
                }
              }
            }
          }
        }
      }
    }
  }
}

extension NfcManagerPlugin: NFCVASReaderSessionDelegate {
  public func readerSessionDidBecomeActive(_ session: NFCVASReaderSession) {
    DispatchQueue.main.sync {
      guard self.vasSession === session else { return }
      flutterApi.vasSessionDidBecomeActive { _ in /* no op */ }
    }
  }

  public func readerSession(_ session: NFCVASReaderSession, didInvalidateWithError error: Error) {
    DispatchQueue.main.sync {
      guard self.vasSession === session else { return }
      self.vasSession = nil
      let pigeonError = NfcReaderSessionErrorPigeon(
        code: convert((error as! NFCReaderError).code),
        message: error.localizedDescription
      )
      flutterApi.vasSessionDidInvalidateWithError(error: pigeonError) { _ in /* no op */ }
    }
  }

  public func readerSession(_ session: NFCVASReaderSession, didReceive responses: [NFCVASResponse]) {
    DispatchQueue.main.sync {
      guard self.vasSession === session else { return }
      flutterApi.vasSessionDidReceive(responses: responses.map { convert($0) }) { _ in /* no op */ }
    }
  }
}

private func convert(_ value: NFCTag, _ completionHandler: @escaping (NFCNDEFTag, TagPigeon?, Error?) -> Void) {
  switch (value) {
  case .feliCa(let tag): convert(tag) { pigeon, error in completionHandler(tag, pigeon, error) }
  case .iso15693(let tag): convert(tag) { pigeon, error in completionHandler(tag, pigeon, error) }
  case .iso7816(let tag): convert(tag) { pigeon, error in completionHandler(tag, pigeon, error) }
  case .miFare(let tag): convert(tag) { pigeon, error in completionHandler(tag, pigeon, error) }
  @unknown default: fatalError()
  }
}

private func convert(_ value: NFCNDEFTag, _ completionHandler: @escaping (TagPigeon?, Error?) -> Void) {
  var pigeon = TagPigeon(handle: NSUUID().uuidString)

  if let value = value as? NFCFeliCaTag {
    pigeon.feliCa = FeliCaPigeon(
      currentSystemCode: FlutterStandardTypedData(bytes: value.currentSystemCode),
      currentIDm: FlutterStandardTypedData(bytes: value.currentIDm)
    )
  }
  else if let value = value as? NFCISO15693Tag {
    pigeon.iso15693 = Iso15693Pigeon(
      icManufacturerCode: Int64(value.icManufacturerCode),
      icSerialNumber: FlutterStandardTypedData(bytes: value.icSerialNumber),
      identifier: FlutterStandardTypedData(bytes: value.identifier)
    )
  }
  else if let value = value as? NFCISO7816Tag {
    pigeon.iso7816 = Iso7816Pigeon(
      initialSelectedAID: value.initialSelectedAID,
      identifier: FlutterStandardTypedData(bytes: value.identifier),
      historicalBytes: value.historicalBytes != nil ? FlutterStandardTypedData(bytes: value.historicalBytes!) : nil,
      applicationData: value.applicationData != nil ? FlutterStandardTypedData(bytes: value.applicationData!) : nil,
      proprietaryApplicationDataCoding: value.proprietaryApplicationDataCoding
    )
  }
  else if let value = value as? NFCMiFareTag {
    pigeon.miFare = MiFarePigeon(
      mifareFamily: convert(value.mifareFamily),
      identifier: FlutterStandardTypedData(bytes: value.identifier),
      historicalBytes: value.historicalBytes != nil ? FlutterStandardTypedData(bytes: value.historicalBytes!) : nil
    )
  }

  value.queryNDEFStatus { status, capacity, error in
    if let error = error {
      completionHandler(nil, error)
      return
    }
    pigeon.ndef = NdefPigeon(
      status: convert(status),
      capacity: Int64(capacity)
    )
    if status == .notSupported {
      completionHandler(pigeon, nil)
      return
    }
    value.readNDEF { message, error in
      if let error = error as? NSError, error.code != 403 {
        completionHandler(nil, error)
        return
      }
      if let message = message {
        pigeon.ndef?.cachedNdefMessage = convert(message)
      }
      completionHandler(pigeon, nil)
    }
  }
}

private func convert(_ value: NdefMessagePigeon) -> NFCNDEFMessage {
  return NFCNDEFMessage(
    records: value.records.map { NFCNDEFPayload(
      format: convert($0.typeNameFormat),
      type: $0.type.data,
      identifier: $0.identifier.data,
      payload: $0.payload.data
    ) }
  )
}

private func convert(_ value: NFCNDEFMessage) -> NdefMessagePigeon {
  return NdefMessagePigeon(records: value.records.map { convert($0) })
}

private func convert(_ value: NFCNDEFPayload) -> NdefPayloadPigeon {
  return NdefPayloadPigeon(
    typeNameFormat: convert(value.typeNameFormat),
    type: FlutterStandardTypedData(bytes: value.type),
    identifier: FlutterStandardTypedData(bytes: value.identifier),
    payload: FlutterStandardTypedData(bytes: value.payload)
  )
}

private func convert(_ value: [PollingOptionPigeon]) -> NFCTagReaderSession.PollingOption {
  var option = NFCTagReaderSession.PollingOption()
  value.forEach { option.insert(convert($0)) }
  return option
}

private func convert(_ value: PollingOptionPigeon) -> NFCTagReaderSession.PollingOption {
  switch (value) {
  case .iso14443: return .iso14443
  case .iso15693: return .iso15693
  case .iso18092: return .iso18092
  }
}

private func convert(_ value: NFCNDEFStatus) -> NdefStatusPigeon {
  switch (value) {
  case .notSupported: return .notSupported
  case .readWrite: return .readWrite
  case .readOnly: return .readOnly
  default: fatalError()
  }
}

private func convert(_ value: FeliCaPollingRequestCodePigeon) -> PollingRequestCode {
  switch (value) {
  case .noRequest: return .noRequest
  case .systemCode: return .systemCode
  case .communicationPerformance: return .communicationPerformance
  }
}

private func convert(_ value: FeliCaPollingTimeSlotPigeon) -> PollingTimeSlot {
  switch (value) {
  case .max1: return .max1
  case .max2: return .max2
  case .max4: return .max4
  case .max8: return .max8
  case .max16: return .max16
  }
}

// Validation helpers complete the request on failure; callers must return when nil is returned.
private func validatedUInt8<T>(_ value: Int64, name: String, completion: (Result<T, Error>) -> Void) -> UInt8? {
  guard let value = UInt8(exactly: value) else {
    completion(.failure(FlutterError(code: "invalid_argument", message: "\(name) must be between 0 and 255.", details: nil)))
    return nil
  }
  return value
}

private func validatedApdu(_ value: FlutterStandardTypedData, completion: (Result<Iso7816ResponseApduPigeon, Error>) -> Void) -> NFCISO7816APDU? {
  guard let apdu = NFCISO7816APDU(data: value.data) else {
    completion(.failure(FlutterError(code: "invalid_argument", message: "Data does not contain a valid ISO 7816 APDU.", details: nil)))
    return nil
  }
  return apdu
}

private func validatedApdu(_ value: Iso7816ApduPigeon, completion: (Result<Iso7816ResponseApduPigeon, Error>) -> Void) -> NFCISO7816APDU? {
  guard let instructionClass = UInt8(exactly: value.instructionClass),
        let instructionCode = UInt8(exactly: value.instructionCode),
        let p1Parameter = UInt8(exactly: value.p1Parameter),
        let p2Parameter = UInt8(exactly: value.p2Parameter) else {
    completion(.failure(FlutterError(code: "invalid_argument", message: "APDU header fields must be between 0 and 255.", details: nil)))
    return nil
  }
  return NFCISO7816APDU(
    instructionClass: instructionClass,
    instructionCode: instructionCode,
    p1Parameter: p1Parameter,
    p2Parameter: p2Parameter,
    data: value.data.data,
    expectedResponseLength: Int(value.expectedResponseLength)
  )
}

private func convert(_ value: [Iso15693RequestFlagPigeon]) -> RequestFlag {
  var flag = RequestFlag()
  value.forEach { flag.insert(convert($0)) }
  return flag
}

private func convert(_ value: NfcVasCommandConfigurationPigeon) -> NFCVASCommandConfiguration {
  return NFCVASCommandConfiguration(
    vasMode: convert(value.mode),
    passTypeIdentifier: value.passIdentifier,
    url: (value.url == nil) ? nil : URL(string: value.url!)
  )
}

private func convert(_ value: NFCVASResponse) -> NfcVasResponsePigeon {
  return NfcVasResponsePigeon(
    status: convert(value.status),
    vasData: FlutterStandardTypedData(bytes: value.vasData),
    mobileToken: FlutterStandardTypedData(bytes: value.mobileToken)
  )
}

private func convert(_ value: Iso15693RequestFlagPigeon) -> RequestFlag {
  switch (value) {
  case .address: return .address
  case .dualSubCarriers: return .dualSubCarriers
  case .highDataRate: return .highDataRate
  case .option: return .option
  case .protocolExtension: return .protocolExtension
  case .select: return .select
  }
}

private func convert(_ value: NFCMiFareFamily) -> MiFareFamilyPigeon {
  switch (value) {
  case .unknown: return .unknown
  case .ultralight: return .ultralight
  case .plus: return .plus
  case .desfire: return .desfire
  @unknown default: fatalError()
  }
}

private func convert(_ value: TypeNameFormatPigeon) -> NFCTypeNameFormat {
  switch (value) {
  case .empty: return .empty
  case .wellKnown: return .nfcWellKnown
  case .media: return .media
  case .absoluteUri: return .absoluteURI
  case .external: return .nfcExternal
  case .unknown: return .unknown
  case .unchanged: return .unchanged
  }
}

private func convert(_ value: NFCTypeNameFormat) -> TypeNameFormatPigeon {
  switch (value) {
  case .empty: return .empty
  case .nfcWellKnown: return .wellKnown
  case .media: return .media
  case .absoluteURI: return .absoluteUri
  case .nfcExternal: return .external
  case .unknown: return .unknown
  case .unchanged: return .unchanged
  @unknown default: fatalError()
  }
}

private func convert(_ value: NfcVasCommandConfigurationModePigeon) -> NFCVASCommandConfiguration.Mode {
  switch value {
  case .normal: return .normal
  case .urlOnly: return .urlOnly
  }
}

private func convert(_ value: NFCReaderError.Code) -> NfcReaderErrorCodePigeon {
  switch value {
  case .readerSessionInvalidationErrorFirstNDEFTagRead: return .readerSessionInvalidationErrorFirstNdefTagRead
  case .readerSessionInvalidationErrorSessionTerminatedUnexpectedly: return .readerSessionInvalidationErrorSessionTerminatedUnexpectedly
  case .readerSessionInvalidationErrorSessionTimeout: return .readerSessionInvalidationErrorSessionTimeout
  case .readerSessionInvalidationErrorSystemIsBusy: return .readerSessionInvalidationErrorSystemIsBusy
  case .readerSessionInvalidationErrorUserCanceled: return .readerSessionInvalidationErrorUserCanceled
  case .ndefReaderSessionErrorTagNotWritable: return .ndefReaderSessionErrorTagNotWritable
  case .ndefReaderSessionErrorTagSizeTooSmall: return .ndefReaderSessionErrorTagSizeTooSmall
  case .ndefReaderSessionErrorTagUpdateFailure: return .ndefReaderSessionErrorTagUpdateFailure
  case .ndefReaderSessionErrorZeroLengthMessage: return .ndefReaderSessionErrorZeroLengthMessage
  case .readerTransceiveErrorRetryExceeded: return .readerTransceiveErrorRetryExceeded
  case .readerTransceiveErrorTagConnectionLost: return .readerTransceiveErrorTagConnectionLost
  case .readerTransceiveErrorTagNotConnected: return .readerTransceiveErrorTagNotConnected
  case .readerTransceiveErrorTagResponseError: return .readerTransceiveErrorTagResponseError
  case .readerTransceiveErrorSessionInvalidated: return .readerTransceiveErrorSessionInvalidated
  case .readerTransceiveErrorPacketTooLong: return .readerTransceiveErrorPacketTooLong
  case .tagCommandConfigurationErrorInvalidParameters: return .tagCommandConfigurationErrorInvalidParameters
  case .readerErrorUnsupportedFeature: return .readerErrorUnsupportedFeature
  case .readerErrorInvalidParameter: return .readerErrorInvalidParameter
  case .readerErrorInvalidParameterLength: return .readerErrorInvalidParameterLength
  case .readerErrorParameterOutOfBound: return .readerErrorParameterOutOfBound
  case .readerErrorRadioDisabled: return .readerErrorRadioDisabled
  case .readerErrorSecurityViolation: return .readerErrorSecurityViolation
  default:
    // Introduced in iOS SDK 26; since we added it before 26 was widely adopted, compare `rawValue` to maintain backward compatibility.
    // See: https://github.com/okadan/flutter-nfc-manager/issues/249
    if (value.rawValue == 7) { return .readerErrorIneligible }
    if (value.rawValue == 8) { return .readerErrorAccessNotAccepted }
    fatalError()
  }
}

private func convert(_ value: NFCVASResponse.ErrorCode) -> NfcVasResponseErrorCodePigeon {
  switch (value) {
  case .success: return .success
  case .userIntervention: return .userIntervention
  case .dataNotActivated: return .dataNotActivated
  case .dataNotFound: return .dataNotFound
  case .incorrectData: return .incorrectData
  case .unsupportedApplicationVersion: return .unsupportedApplicationVersion
  case .wrongLCField: return .wrongLCField
  case .wrongParameters: return .wrongParameters
  @unknown default: fatalError()
  }
}

private func convert(_ value1: Int64, _ value2: Int64) -> NSRange {
  return NSRange(location: Int(value1), length: Int(value2))
}

extension FlutterError: Error {}
