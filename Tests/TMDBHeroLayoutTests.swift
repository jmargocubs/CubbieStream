import CoreGraphics
import Foundation

@main
struct TMDBHeroLayoutTests {
    static func main() {
        // iPhone 16 Plus portrait: 430 pt wide, 59 pt top inset.
        let hero = CGSize(width: 430, height: TMDBHeroLayout.height(width: 430, topInset: 59))
        precondition(hero.height == 451.5 + 59, "Hero is shorter than the old 566 pt slab")

        for aspect in [16.0 / 9.0, 1.85, 2.39] as [CGFloat] {
            let frame = TMDBHeroLayout.artworkFrame(imageAspect: aspect, container: hero, topInset: 59)
            precondition(frame.minY == 0 && frame.width == hero.width, "Landscape art is full-bleed from the top")
            let visibleWidth = (frame.width / frame.height) / aspect
            precondition(visibleWidth >= TMDBHeroLayout.minimumVisibleWidth - 0.001,
                         "Landscape art is never cropped below the minimum visible width")
            precondition(frame.height >= hero.width / aspect,
                         "Landscape art is never fitted into a band thinner than its natural height")
            precondition(frame.height > hero.height * 0.5 || aspect > 2, "16:9 art covers most of the hero")
        }

        let poster = TMDBHeroLayout.artworkFrame(imageAspect: 2.0 / 3.0, container: hero, topInset: 59)
        precondition(abs(poster.width / poster.height - 2.0 / 3.0) < 0.001, "A poster keeps its aspect ratio")
        precondition(poster.minY == 67 && abs(poster.midX - hero.width / 2) < 0.001, "A poster sits centred below the status bar")
        precondition(poster.maxY <= hero.height * 0.66 + 0.001, "A poster leaves the title region clear")

        // Landscape iPhone width (932 pt): still full width, aspect-bounded crop.
        let wide = CGSize(width: 932, height: TMDBHeroLayout.height(width: 932, topInset: 0))
        let wideFrame = TMDBHeroLayout.artworkFrame(imageAspect: 16.0 / 9.0, container: wide, topInset: 0)
        precondition(wideFrame.width == 932 && wideFrame.height <= wide.height * 0.86 + 0.001)

        precondition(TMDBHeroLayout.artworkFrame(imageAspect: 0, container: hero, topInset: 59).size == hero,
                     "A degenerate image fills the hero instead of collapsing")
        print("TMDB hero layout tests passed")
    }
}
