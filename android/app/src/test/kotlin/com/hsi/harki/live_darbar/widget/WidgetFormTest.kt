package com.hsi.harki.live_darbar.widget

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * What the widget shows at each height. Hark, 7 November: the widget was
 * "too big". On his Moto g56 it went on the home screen 2 rows high, 285 dp,
 * for about 145 dp of content. It now goes on 1 row, about 133 dp there.
 * Then he asked why the 1 row widget lost "Hukamnama · date · Ang": it must
 * keep that line, and the meaning too. Run with
 * `./gradlew :app:testDebugUnitTest` from the android directory.
 */
class WidgetFormTest {
    @Test
    fun oneRowOnAMotoG56ShowsEveryPart() {
        val form = WidgetForm.forHeight(133f)
        assertEquals(WidgetForm.ROW, form)
        assertTrue(form.showsHeading)
        assertTrue(form.showsMeaning)
        assertTrue(form.tight)
        assertEquals(1, form.lineMaxLines)
    }

    @Test
    fun twoRowsShowEverythingWithTheFullSpacing() {
        val form = WidgetForm.forHeight(285f)
        assertEquals(WidgetForm.FULL, form)
        assertTrue(form.showsHeading)
        assertTrue(form.showsMeaning)
        assertFalse(form.tight)
        assertEquals(2, form.lineMaxLines)
    }

    @Test
    fun aShortRowKeepsTheTopLineBeforeTheMeaning() {
        val form = WidgetForm.forHeight(110f)
        assertEquals(WidgetForm.SHORT, form)
        assertTrue(form.showsHeading)
        assertFalse(form.showsMeaning)
    }

    @Test
    fun theSmallestRowKeepsTheLineAndTheButtons() {
        val form = WidgetForm.forHeight(90f)
        assertEquals(WidgetForm.LINE, form)
        assertFalse(form.showsHeading)
        assertFalse(form.showsMeaning)
        assertEquals(1, form.lineMaxLines)
    }

    @Test
    fun theTopLineShowsFrom100Dp() {
        for (form in WidgetForm.entries) {
            assertEquals(form.name, form.minHeightDp >= 100f, form.showsHeading)
        }
    }

    @Test
    fun eachFormStartsAtItsOwnHeight() {
        assertEquals(WidgetForm.LINE, WidgetForm.forHeight(99.9f))
        assertEquals(WidgetForm.SHORT, WidgetForm.forHeight(100f))
        assertEquals(WidgetForm.SHORT, WidgetForm.forHeight(119.9f))
        assertEquals(WidgetForm.ROW, WidgetForm.forHeight(120f))
        assertEquals(WidgetForm.ROW, WidgetForm.forHeight(159.9f))
        assertEquals(WidgetForm.FULL, WidgetForm.forHeight(160f))
    }

    @Test
    fun eachFormFitsTheHeightItStartsAt() {
        // At every font scale the form chosen for a height fits in it, with
        // the Rahao line at 1 line. LINE is the floor: it has no start height.
        for (scale in SCALES) {
            var height = WidgetForm.LINE.neededDp(scale)
            while (height <= 300f) {
                val form = WidgetForm.forHeight(height, scale)
                assertTrue(
                    "${form.name} needs ${form.neededDp(scale)} dp of $height at $scale",
                    form.neededDp(scale) <= height,
                )
                height += 0.5f
            }
        }
    }

    @Test
    fun theLineAndTheButtonsFitAPortraitRowUpToTwiceTheFontSize() {
        // 102 dp is Android's size of 1 portrait row on a 5 by 4 phone grid.
        assertEquals(82f, WidgetForm.LINE.neededDp(1f), 0.01f)
        for (scale in SCALES) assertTrue(WidgetForm.LINE.neededDp(scale) <= 102f)
    }

    @Test
    fun largeTextDropsTheMeaningThenTheTopLine() {
        // Hark's Moto g56: 1 row of about 133 dp.
        assertEquals(WidgetForm.ROW, WidgetForm.forHeight(133f, 1.3f))
        assertEquals(WidgetForm.SHORT, WidgetForm.forHeight(133f, 1.5f))
        assertEquals(WidgetForm.LINE, WidgetForm.forHeight(110f, 1.5f))
        assertEquals(WidgetForm.ROW, WidgetForm.forHeight(160f, 1.5f))
    }

    @Test
    fun beforeAndroid12EachWayUpTakesItsOwnHeight() {
        // Upright the widget has its maximum height, sideways its minimum.
        val (landscape, portrait) = WidgetForm.forSizes(105f, 180f, 1f)
        assertEquals(WidgetForm.SHORT, landscape)
        assertEquals(WidgetForm.FULL, portrait)
    }

    @Test
    fun anUnknownHeightShowsEverything() {
        // A launcher before Android 12 can leave the size out. The widget then
        // draws as it always did.
        assertEquals(WidgetForm.FULL, WidgetForm.forHeight(0f))
    }

    @Test
    fun theFormsGrowInOrder() {
        // Android 12 picks the biggest form that fits from a list of sizes, so
        // each form must need more room than the one before it.
        for (scale in SCALES) {
            val heights = WidgetForm.entries.map { it.startsAtDp(scale) }
            assertEquals(heights.distinct().sorted(), heights)
            assertEquals(0f, heights.first())
        }
    }

    private companion object {
        val SCALES = listOf(0.85f, 1f, 1.15f, 1.3f, 1.5f, 1.8f, 2f)
    }
}
