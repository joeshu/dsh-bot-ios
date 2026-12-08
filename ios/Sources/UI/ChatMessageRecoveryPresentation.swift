/// A retry receipt describes an earlier attempt, not the outcome of the next
/// attempt. Keep it separate from the current message's recovery affordance.
struct ChatMessageRecoveryPresentation {
    let showsIncomplete: Bool
    let offersContinuation: Bool
    let showsRetryReceipt: Bool

    init(isAssistant: Bool, isTail: Bool, isStreaming: Bool, incomplete: Bool,
         reasoningOnly: Bool, retried: Bool, recoveryInDock: Bool) {
        let needsRecovery = isAssistant && (incomplete || reasoningOnly)
        // A continued historical fragment needs no action. A retried tail can
        // still fail again and must not lose its recovery control.
        let visibleRecovery = needsRecovery && (!retried || isTail)
            && !(isTail && (isStreaming || recoveryInDock))
        showsIncomplete = visibleRecovery
        offersContinuation = visibleRecovery && isTail && !isStreaming
        showsRetryReceipt = isAssistant && retried
    }
}
