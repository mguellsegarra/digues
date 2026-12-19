package dev.ondori.digues.domain

import org.junit.Test
import org.junit.Assert.*
class VoiceWindowTest {
    private val clip = VoiceTrim(10_000, 2_500, 7_500)
    private val strip = VoiceWindow(clip, 252, 1f)

    @Test fun handlesAndWaveUseTheirInnerTrack() {
        assertEquals(56, strip.count)
        assertEquals(2f, strip.barWidth, 0f)
        assertEquals(61f, strip.startKnob, 0f)
        assertEquals(191f, strip.endKnob, 0f)
        assertEquals(126f, strip.center, 0f)
        assertTrue(strip.fitsTime(32f))
        assertFalse(strip.fitsTime(96f))
        assertEquals(0f, strip.position(4f), 0f)
        assertEquals(.5f, strip.position(126f), .00001f)
        assertEquals(1f, strip.position(245f), 0f)
    }

    @Test fun offCenterGrabPreservesTheOffsetAndCannotInvertTrims() {
        assertEquals(VoiceTarget.Start, strip.hit(67f, 4f, 64f))
        assertEquals(VoiceTarget.End, strip.hit(202f, 4f, 64f))
        assertEquals(VoiceTarget.Playback, strip.hit(147f, 5f, 64f))
        assertEquals(VoiceTarget.Position, strip.hit(126f, 17f, 64f))
        assertEquals(clip, strip.move(VoiceTarget.Start, 0f))
        assertEquals(clip, strip.move(VoiceTarget.Start, Float.NaN))
        assertEquals(clip.left(5_000), strip.move(VoiceTarget.Start, 56f))
        assertEquals(clip.right(5_000), strip.move(VoiceTarget.End, -56f))
        assertEquals(clip.right(3_000), strip.move(VoiceTarget.End, -640f))
        assertEquals(clip.left(7_000), strip.move(VoiceTarget.Start, 435f))
    }

    @Test fun narrowSelectionStillLeavesBothHandlesReachable() {
        val short = VoiceWindow(clip.copy(end = 3_000), 252, 1f)
        assertFalse(short.fitsPlay)
        assertTrue(short.playCenter > short.endKnob)
        assertEquals(VoiceTarget.Playback, short.hit(short.playCenter, 0f, 64f))
        val tail = VoiceWindow(VoiceTrim(12_000, 11_500), 252, 1f)
        assertTrue(tail.playCenter < tail.startKnob)
        assertTrue(tail.fitsTime(32f))
        assertEquals(VoiceTarget.Playback, tail.hit(tail.playCenter, 0f, 64f))
        assertEquals(VoiceTarget.Start, tail.hit(tail.startKnob, 0f, 64f))
        assertEquals(VoiceTarget.Start, short.hit(short.startKnob + 8, 0f, 24f))
        assertEquals(VoiceTarget.End, short.hit(short.endKnob - 8, 0f, 24f))
        assertTrue(VoiceWindow(clip, 22, 3f).position(0f).isFinite())
    }

    @Test fun peaksUseTheFullRecordingRangeAndSilenceNeverMakesPhantomBars() {
        val values = strip.levels(listOf(.1f, .5f, .9f, .1f))
        assertEquals(0f, values.first(), 0f)
        assertEquals(.5f, values[15], .0001f)
        assertEquals(1f, values[35], 0f)
        assertTrue(strip.levels(emptyList()).all { it == 0f })
        assertTrue(strip.levels(listOf(.7f, .7f)).all { it == 0f })
    }
}
