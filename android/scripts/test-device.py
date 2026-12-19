#!/usr/bin/env python3
"""Run the requested AndroidJUnitRunner scenario on one current, nonphysical Simlock lease."""

import argparse
import json
import os
from pathlib import Path
import re
import subprocess
import time

PACKAGE = "dev.ondori.digues"
RUNNER = f"{PACKAGE}.test/androidx.test.runner.AndroidJUnitRunner"
APK = Path(__file__).resolve().parents[1] / "app/build/outputs/apk"
LOCAL = ("ui.MediaViewerUiTest#fifthsDoNotStealCentralTapsAndPinchAlwaysKeepsTheSelectedPixel",
         "ui.LinkResolverTest", "core.NativeCoreTest", "media.ShareInputTest", "media.VoiceEncoderTest", "media.PhotoExportTest", "ui.VoiceQrTest", "ui.InviteImageTest", "ui.BubbleFormatTest", "ui.WallpaperEdgeTest", "ui.HistorySeparatorsTest", "ui.DeliveryTest", "ui.RequestOptionsTest", "ui.MediaFailureTest#failedPhotoCanBeReopenedOrRetriedWithoutLosingItsPage",
         "LinkPreviewStoreTest", "media.MediaCacheTest", "media.StickerArchivesTest", "ui.PackagedCatalogTest", "webxdc.SiteDataTest")
SCENARIOS = {
    "local": (LOCAL, None),
    "requests": (("ui.RequestOptionsTest", "ui.MediaFailureTest#failedPhotoCanBeReopenedOrRetriedWithoutLosingItsPage",), None),
    "delivery": (("ui.DeliveryTest",), None),
    "separators": (("ui.HistorySeparatorsTest",), None),
    "catalog-strings": (("ui.PackagedCatalogTest",), None),
    "languages": (("ui.LanguageUiTest",), "diguesLanguages"),
    "reference": (("ui.VisualReferenceTest",), None),
    "notifications": (("ui.NotificationUiTest",), "diguesNotices"),
    "folders": (("ui.FolderUiTest#createReorderAndSwipeBetweenRealFolders",), "diguesFolders"),
    "row-swipes": (("ui.FolderUiTest#rowActionsPreservePinOnUndoAndNeverDeleteOnCancel",), "diguesRowSwipes"),
    "site-data": (("webxdc.SiteDataTest",), None),
    "media-cache": (("media.MediaCacheTest",), None),
    "preview-store": (("LinkPreviewStoreTest",), None),
    "link-fetch": (("ui.LinkPreviewUiTest#publicOpenGraphImageIsDecodedAndCachedPerProfile",), "diguesLinkFetch"),
    "privacy": (("ui.LinkPreviewUiTest#privacyControlsAndSecureFlagFollowTheVisibleSettings",), "diguesPrivacy"),
    "preview-send": (("ui.LinkPreviewUiTest#pastingCleansBeforePreviewAndOnlyTheChosenCardTravelsWithTheMessage",), "diguesPreview"),
    "preview-receive": (("ui.LinkPreviewUiTest#receivedLinkVisibilityIsLocalAndOriginalKeepsTheTrackingFields",), "diguesReceivedLink"),
    "paste-image": (("ui.LinkPreviewUiTest#pastingAnImageGivesEditablePreviewBeforeSendingOneCopy",), "diguesPasteImage"),
    "clipboard": (("ui.LinkPreviewUiTest#copyKeepsFormattingPrivateAndOnlyPastedLinksAreCleaned",), "diguesClipboard"),
    "emoji": (("ui.PanelUiTest#flagSearchComposedDeletionAndHoldDoNotSplitEmojiOrChangeProfiles",), "diguesEmoji"),
    "shelf": (("ui.PanelUiTest#receivedGifAndStickerAreResentWithoutTheirOriginalCaptionOrChangingTheDraft",), "diguesShelf"),
    "vector": (("ui.PanelUiTest#vectorPackRendersSendsAndReceivesWithoutCrossingCaches",), "diguesTgs"),
    "marks": (("ui.LinkPreviewUiTest#transformInstalledStickerAndAddAFramedCaptionOnAPastedPhoto",), "diguesPhotoMarks"),
    "card": (("ui.CardUiTest#shareKeyedContactImportAndOpenExactlyThatProfileAndChat",), "diguesCard"),
    "card-list": (("ui.CardUiTest#multiContactImportPreservesBothRecipientsAndOpensTheChosenProfile",), "diguesMultiCard"),
    "card-block": (("ui.CardUiTest#ownAndBlockedCardsStayInertAndSettingsCanRestoreTheContact",), "diguesCardBlock"),
    "download": (("ui.DownloadUiTest#downloadBothAttachmentsFromOfflineQueueAndPlayInline",), "diguesDownload"),
    "reader": (("ui.SpeechUiTest#readAloudPauseResumeChangeSpeedAndRecord",), "diguesReader"),
    "recognize": (("ui.SpeechUiTest#transcribeActualEncodedSpeechFromEncryptedTestPeer",), "diguesRecognizer"),
    "speech-settings": (("ui.VoiceServerUiTest#confirmOriginBeforeUsingServerAndWarnOnlyWhenAKeyExists",), "diguesSpeechSettings"),
    "speech-loop": (("ui.VoiceServerUiTest#serverReceivesOnlyRequestedAudioAndTextAndDictationStaysInComposer",), "diguesSpeechLoop"),
    "speech-isolation": (("ui.VoiceServerUiTest#noRetryToAnotherServerOrResultFromSupersededSettings",), "diguesSpeechIsolation"),
    "theme": (("ui.AppearanceUiTest#createCustomizeUseAndRemoveAnIndependentTheme",), "diguesTheme"),
    "per-chat": (("ui.AppearanceUiTest#changingOneChatRetainsTheOtherPaletteAccountAndGallery",), "diguesPerChat"),
    "tab-settings": (("ui.AppearanceUiTest#hidingTabsLeavesSettingsReachableAndCanBeReversed",), "diguesToggleTabs"),
    "launcher": (("ui.AppearanceUiTest#changingTheLauncherIconKeepsOneEntryAndPreservesOpenRoutes",), "diguesLauncher"),
    "settings-header": (("ui.SettingsHeaderTest#changingAndDiscardingEditsOnlyTouchesTheChosenProfile",), "diguesHeader"),
    "profile-qr": (("ui.SettingsHeaderTest#displayedQrDecodesToTheActiveInviteOnBothAccounts",), "diguesProfileQr"),
    "group-qr": (("ui.SettingsHeaderTest#groupAndBroadcastUseTheirOwnInviteNotTheProfile",), "diguesGroupQr"),
    "paste-invite": (("ui.SettingsHeaderTest#pastingAnInviteFromAContactNeedsAConfirmation",), "diguesPasteLink"),
    "recovery": (("ui.BackupUiTest#hideKeyOnStopAndPreserveLinkAcrossRecreation",), "diguesRecovery"),
    "save-restore": (("ui.BackupUiTest#saveRetryAndRestoreFromAnAlreadyClosedProvider",), "diguesSaveRestore"),
    "legacy-restore": (("ui.BackupUiTest#cancelOnWelcomeThenUseALegacyArchiveWithNoPassphrase",), "diguesLegacyBackup"),
    "scanner": (("ui.ScanUiTest#directAndCameraPickersReadAnotherProfilesQrButWaitForConfirmation",), "diguesScan"),
    "proxies": (("ui.RelayUiTest#scannedProxiesWaitForConfirmationAndDeletingAnActiveProxyDisablesIt",), "diguesProxies"),
    "relays": (("ui.RelayUiTest#relayInspectionAndDiscoveryNeverChangeAccountsAndOnlyTheAddedTransportIsRemoved",), "diguesRelays"),
    "poll": (("ui.WebxdcUiTest#createPublicPollAndVoteInTheEncryptedChat",), "diguesNewPoll"),
    "poll-menu": (("ui.WebxdcUiTest#resultSheetAndMenuKeepThePollVisible",), "diguesPollMenu"),
    "webxdc": (("ui.WebxdcUiTest#bridgeKeepsIdentityAndMinimizedStateAndImportsThroughAndroid",), "diguesWebxdcBridge"),
    "webxdc-replay": (("ui.WebxdcUiTest#replacementListenerReplaysFromItsOwnSerial",), "diguesWebxdcReplay"),
    "site-delete": (("ui.WebxdcUiTest#deletingAnOpenLocalAppClosesItsWindowAndRemovesItsSite",), "diguesWebxdcDelete"),
    "audio-seek": (("ui.SpeechUiTest#verticalScrollAndCancelNeverStartPlaybackAndScrubbingDoes",), "diguesAudioSeek"),
    "video-in": (("ui.CallUiTest#incomingVideo",), "diguesVideoIn"),
    "video-out": (("ui.CallUiTest#outgoingVideo",), "diguesVideoOut"),
    "sticker-catalog": (("ui.CatalogUiTest#delayedSplitRepliesRespectRequestedRowsAndProfiles",), "diguesStickerCatalog"),
    "profile-order": (("ui.ProfileUiTest#changingProfileOrderPersistsWithoutSwitchingOrReplacingDrafts",), "diguesOrder"),
    "setup-links": (("ui.ProfileUiTest#setupHidesCredentialsAndRestoresSelectionWhenACodeFails",), "diguesSetupLinks"),
    "unavailable": (("ui.MediaFailureTest",), "diguesBadVideo"),
    "viewer": (("ui.MediaViewerUiTest#edgesPinchResetCancellationAndVerticalDismissal",), "diguesViewerGestures"),
    "video-viewer": (("ui.MediaViewerUiTest#videoDoubleTapScrubbingPauseResumeAndSave",), "diguesVideoViewer"),
    "catalog-order": (("ui.CatalogUiTest#shuffleKeepsInstallationTargetsBoundToEachRow",), "diguesCatalogOrder"),
    "pack-cover": (("ui.CatalogUiTest#checkedAnimatedCoverOpaqueEntriesAndOpenAsApp",), "diguesPackCover"),
    "gallery-ui": (("ui.GalleryUiTest#liveCameraSpansTwoRowsAndChoosingPhotosNeverMovesTheGrid",), "diguesGalleryPicker"),
    "gallery-albums": (("ui.GalleryUiTest#browseAcrossAlbumsAndRevokeOnePhotoWithoutChangingOthers",), "diguesAlbums"),
    "gallery-scale": (("ui.GalleryUiTest#changingFontSizeKeepsTheSameSelectionAndUnsentCaption",), "diguesGalleryFont"),
    "webxdc-info": (("ui.WebxdcUiTest#tappingAnInfoMessageNavigatesTheSameOpenAppToItsFragment",), "diguesAppInfo"),
    "webxdc-notification": (("ui.WebxdcUiTest#appNotificationResolvesTheReceivingProfileAndTheExactLocation",), "diguesAppNotify"),
    "read-chats": (("ui.DialogSelectionUiTest#handlesNewMailAndLimitsReadAllToTheOpenFolderOrProfile",), "diguesReadBatch"),
    "edit-chats": (("ui.DialogSelectionUiTest#pinMuteArchiveAndDeleteOnlyNewlyCreatedEmptyGroups",), "diguesActionBatch"),
    "edit-contacts": (("ui.ContactSelectionUiTest#deleteSelectedAndSwipeRemoveOnlyTheFilteredContactsKeepingChatsAndDrafts",), "diguesContactBatch"),
    "table": (("ui.GroupUiTest#wideTableOpensPansZoomsAndCopiesTheEntireMessageGrid",), "diguesTable"),
    "scroll-setup": (("ui.ScrollFixtureTest#addTemporaryGroupsAndDrafts",), "diguesScrollSetup"),
    "scroll-cleanup": (("ui.ScrollFixtureTest#removeOnlyUntouchedTemporaryGroups",), "diguesScrollCleanup"),
    "font": (("ui.AppearanceUiTest#customFontMatchesThePreviewAndSystemModeFollowsLiveScaleChanges",), "diguesFont"),
    "pack-emoji": (("ui.PanelUiTest#onlyTheChosenPackKeepsAnimatingAfterDroppingBelowOneHundredTags",), "diguesPackEmoji"),
    "header-focus": (("ui.SettingsHeaderTest#focusScrollingStaysPutAndSlowFingerDragsSnapByHalfAnAvatar",), "diguesHeaderFocus"),
    "peek": (("ui.FolderUiTest#previewLeavesEveryActionAboveNavigationAndPreservesUnread",), "diguesPreviewRows"),
    "music": (("ui.SpeechUiTest#musicUsesItsTagsAndSwitchesToAnInteractiveTrackWithoutMovingRows",), "diguesMusic"),
    "document": (("ui.SpeechUiTest#attachmentOverflowExportsTheChosenDocumentAfterTheMenuCloses",), "diguesExportDocument"),
    "first-backup": (("ui.BackupUiTest#welcomeKeepsTheSavedBackupAndOffersTheActiveProfile",), "diguesFirstBackup"),
    "voice-actions": (("ui.VoiceServerUiTest#accessibleVoiceActionsLockSwitchAndCancelWithoutSending",), "diguesVoiceActions"),
    "first-contact": (("ui.ContactRequestUiTest#receiveFirstContactFromAnUnknownEncryptedSender",), "diguesFirstContact"),
    "accept-request": (("ui.ContactRequestUiTest#acceptOnlyAfterTwoCancelledConfirmationsThenReplyToTheSameSender",), "diguesAcceptRequest"),
    "file-draft": (("ui.DraftUiTest#changingACaptionKeepsTheFileUntilExplicitlyRemovedAndReopeningRestoresBoth",), "diguesFileDraft"),
    "failed-reply": (("ui.NotificationUiTest#failedRemoteInputPreservesTheExistingDraftAndKeepsThePublicNotificationRedacted",), "diguesNotices"),
    "receive-link": (("ui.BackupUiTest#receiveSecondDeviceFromTheWelcomeScreen",), "diguesReceiveLink"),
    "retry-invite": (("ui.ProfileUiTest#failedInvitationRetainsTheAccountAndCannotFollowAnotherProfile",), "diguesRetryInvite"),
    "sticker-bot": (("ui.CatalogUiTest#receivedStickerRequestsItsPackFromOnlyTheConfirmedDevice",), "diguesPackBot"),
    "shortcuts": (("ui.ProfileUiTest#profileShortcutsSelectAndToggleOfflineWithoutChangingProfile",), "diguesShortcuts"),
    "archive-pull": (("ui.FolderUiTest#pullingAndSwipingPinsAndHidesTheArchiveOnlyHere",), "diguesArchivePull"),
    "pin-order": (("ui.DialogSelectionUiTest#reorderPinsByDraggingAndAccessibilityWithoutMovingOtherDialogs",), "diguesReorderPins"),
    "pin-edges": (("ui.DialogSelectionUiTest#holdingTheGripAtTheEdgeReachesTheLastPinAndCancellationKeepsTheOrder",), "diguesDragEdges"),
    "archive-list": (("ui.FolderUiTest#firstPullReturnsTheArchiveAfterPagingInALongList",), "diguesLongArchive"),
    "edit-group": (("ui.PeerEditorUiTest#cancelSaveAndRemoveMetadataFromAnEmptyGroup",), "diguesEditGroup"),
    "edit-channel": (("ui.PeerEditorUiTest#cancelSaveAndRemoveMetadataFromAnUnpublishedChannel",), "diguesEditChannel"),
    "folder-editor": (("ui.FolderUiTest#stageChatTypesAndExceptionsAndRemoveOnlyTheNewFolder",), "diguesFolderEditor"),
    "folder-sync": (("ui.FolderSyncUiTest#persistedTreeSyncsBothWaysAndEachProfileHasItsOwnFile",), "diguesFolderSync"),
    "folder-sync-stop": (("ui.FolderSyncUiTest#offlineKeepsLocalChangesPrivateAndDisablingReleasesTheGrant",), "diguesFolderSyncStop"),
    "photo-crop": (("ui.LinkPreviewUiTest#cancelKeepsTheOriginalAndAPinchedSquareSurvivesTransfer",), "diguesCrop"),
    "photo-reply": (("ui.GroupUiTest#privatePhotoRepliesShowOriginalAndJumpAcrossChats",), "diguesPhotoReply"),
    "wallpaper-bars": (("ui.AppearanceUiTest#barIconsTrackTheActiveChatAndRestoreOnExit",), "diguesWallpaperBars"),
    "pack-select": (("ui.StickerSelectionUiTest#shareCancelAndRemoveOnlyChosenPacks",), "diguesSelectPacks"),
    "app-catalog": (("ui.AppCatalogUiTest#failedSourceCanRecoverTheCachedDefaultWithoutForgettingTheCustomAddress",), "diguesAppCatalog"),
    "app-pin": (("ui.AppCatalogUiTest#pinRealCatalogAppPickItsIconMoveItAndCheckItOffline",), "diguesAppPin"),
    "spoiler": (("ui.GroupUiTest#concealedTextReservesItsFullBoundsAndBlocksAccessibilityUntilRevealed",), "diguesSpoiler"),
    "format": (("ui.GroupUiTest#formatSelectionSendAndReopenFromBothProfiles",), "diguesFormat"),
    "mentions": (("ui.GroupUiTest#mentionsAndSearchHighlightTheActualVisibleWords",), "diguesMentions"),
    "reactors": (("ui.GroupUiTest#avatarsAndTogglingReflectBothProfilesInTheEncryptedGroup",), "diguesReactors"),
    "details": (("ui.GroupUiTest#viewReceiptAndOriginalThenFollowBookmarkBackToItsGroup",), "diguesDetails"),
    "private": (("ui.GroupUiTest#replyPrivatelyPreservesTextAndQuotesAGroupMessage",), "diguesPrivateReply"),
    "forward": (("ui.GroupUiTest#forwardToSecondSavedChatWithoutSwitchingOrChangingItsDraft",), "diguesForward"),
    "group-actions": (("ui.GroupUiTest#editPinAndDeleteForEveryoneAcrossProfiles",), "diguesGroupActions"),
    "membership": (("ui.GroupUiTest#chipDeletionBackTrackingAndMemberChanges",), "diguesMembership"),
    "group": (("ui.GroupUiTest#startEncryptedChatCreateGroupMentionMemberAndSearchBySender",), "diguesGroup"),
    "broadcast": (("ui.GroupUiTest#broadcastLinkCreatesAReadOnlySubscriptionOnTheOtherProfile",), "diguesBroadcast"),
    "profile-links": (("ui.ProfileUiTest#incomingLinksRespectProfileAndNeverApplyBeforeConfirmation",), "diguesProfileLinks"),
    "isolation": (("ui.ProfileUiTest#independentDraftsAndBadgesForIdenticalChatIds",), "diguesIsolation"),
    "remove-profile": (("ui.ProfileUiTest#removeOnlyTheAdditionalLocalProfile",), "diguesRemoveProfile"),
    "profiles": (("ui.ProfileUiTest#addSwitchAndReturn",), "diguesProfiles"),
    "onboard": (("ui.OnboardingUiTest",), "diguesOnboard"),
    "reply": (("ui.ChatUiTest#reactSwipeAndSendQuotedReply",), "diguesFirstReply"),
    "received": (("core.PeerDeliveryTest",), "diguesPeer"),
    "send": (("core.PeerProfileTest#sendPhotoVoiceEditForwardAndLocation",), "diguesPeerSend"),
    "share": (("core.PeerProfileTest#shareFromPhotoLibrary",), "diguesPeerShare"),
    "backup": (("core.PeerProfileTest#backupRoundTrip",), "diguesPeerBackup"),
    "cancel-link": (("core.PeerProfileTest#cancellingEitherBeforeOrAfterTheQrReleasesTheProfileAndAllowsANewTransfer",), "diguesCancelTransfer"),
    "link": (("core.PeerProfileTest#linkSecondDevice",), "diguesPeerTransfer"),
    "storage": (("core.PeerProfileTest#inspectStorageAndTranscode",), "diguesPeerStorage"),
    "gallery": (("media.GalleryPageTest",), "diguesGallery"),
    "incoming": (("ui.CallUiTest#answerAndWaitForHangup",), "diguesIncoming"),
    "camera": (("ui.CameraCaptureTest",), "diguesCamera"),
    "saved": (("ui.SavedMessagesTest",), "diguesSaved"),
    "tabs": (("ui.GlassTabTest",), "diguesTabs"),
    "selection": (("ui.AlbumSelectionTest",), "diguesSelection"),
    "voice": (("ui.VoiceUiTest",), "diguesVoice"),
    "search": (("ui.SearchUiTest",), "diguesSearch"),
}


def require(condition, reason):
    if not condition:
        raise SystemExit(reason)


def leased_device(path):
    data = json.loads(path.read_text())
    lease, device = data["lease"], data["device"]
    serial = device["address"]
    require(re.fullmatch(r"emulator-\d+", serial) and device["spec"]["platform"] == "android"
            and not device["physical"] and device["id"] == lease["deviceId"], "Expected an Android emulator lease")
    require(os.getenv("ANDROID_SERIAL", serial) == serial and os.getenv("SIMLOCK_LEASE_ID", lease["id"]) == lease["id"],
            "The active environment points at a different lease")
    status = json.loads(subprocess.check_output(["simlock", "status", "--json"]))
    require(any(entry["id"] == lease["id"] and entry["deviceId"] == device["id"]
                and entry["ttlDeadline"] > (time.time() + 300) * 1000 for entry in status["leases"]),
            "Missing lease or less than five minutes remaining. Renew it before running tests")
    require(any(entry["id"] == device["id"] and entry["state"] == "leased" and not entry["physical"]
                and entry["spec"]["platform"] == "android" for entry in status["devices"]), "Emulator is no longer leased")
    return ["simlock", "adb", "-s", serial]


def report(output):
    for line in output.splitlines():
        if line.startswith("INSTRUMENTATION_STATUS: stream="):
            continue
        if line.startswith("INSTRUMENTATION_STATUS: ") and not line.startswith("INSTRUMENTATION_STATUS: stack="):
            continue
        if line.startswith(("INSTRUMENTATION_CODE:", "INSTRUMENTATION_STATUS_CODE:", "INSTRUMENTATION_RESULT:")):
            continue
        line = re.sub(r"\S+@\S+|(?:https?://|openpgp4fpr:|dc[a-z]+:)\S+|[\w-]{35,}", "[redacted]", line)
        print(line)
    outcomes = re.findall(r"^INSTRUMENTATION_STATUS_CODE: (-?\d+)\s*$", output, re.MULTILINE)
    passed = outcomes.count("0")
    complete = re.search(r"^INSTRUMENTATION_CODE: -1\s*$", output, re.MULTILINE)
    require(complete and passed and set(outcomes) == {"1", "0"} and outcomes.count("1") == passed,
            "The selected tests failed, were skipped, or did not finish")
    print(f"Completed {passed} tests without skips")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--lease", type=Path, required=True, help="JSON response of simlock lease --detach")
    parser.add_argument("--scenario", choices=SCENARIOS, default="local")
    args = parser.parse_args()
    adb = leased_device(args.lease)
    for artifact in ("debug/app-debug.apk", "androidTest/debug/app-debug-androidTest.apk"):
        subprocess.run(adb + ["install", "-r", "-t", str(APK / artifact)], check=True)
    tests, option = SCENARIOS[args.scenario]
    run = ["shell", "am", "instrument", "-w", "-r", "-e", "class", ",".join(f"{PACKAGE}.{test}" for test in tests)]
    if option:
        run += ["-e", option, "true"]
    result = subprocess.run(adb + run + [RUNNER], capture_output=True, text=True, timeout=300)
    report(result.stdout)
    require(result.returncode == 0, "Test runner exited with an error")


if __name__ == "__main__":
    main()
