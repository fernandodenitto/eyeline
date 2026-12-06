enum Fixtures {
    /// Synthetic script in the shape the app is built for.
    static let lesson = """
    ---
    title: "Sourdough: the first loaf"
    section: S2 — Bread basics
    duration: ~6 min
    type: hands-on
    slides: ./slides-brief.md (3 slides)
    exam-domains: none
    ---

    # Teaching script

    **[Slide 1 — Title]**

    Welcome back. Today we bake one loaf, start to finish, and I promise it is
    easier than the internet makes it look. Flour, water, salt and **time** — that
    is the whole ingredient list.

    **[Slide 2]**

    *[Walkthrough]* Weigh `500 g` of flour into the bowl. Do *not* use cups: a cup
    of flour can vary by a third, and `hydration = water / flour` only works with
    weights.

    > **Theory block** — you cannot rush fermentation. The dough decides,
    > not the clock.

    **[Slides 3–4 — shaping, then the oven]**

    Two rules for shaping:

    - Wet hands, never floured hands,
      because flour ends up inside the dough.
    - Tension on the surface, air on the inside.

    1. Preheat for a full hour.
    2. Score with one confident cut.

    **[Screen: the oven camera]**

    ```text
    bake 230C lid on  20 min
    bake 210C lid off 25 min
    ```

    ## Decision forks

    | Choice | Pick it when | Cost |
    |---|---|---|
    | Dutch oven | You want crust | Heavy |
    | Baking stone | You bake `2+` loaves | Needs steam |

    **[Closing]** That is the loaf. Next time: why yours came out flat.

    ## Resources

    - A link: https://example.com/bread
    - Another: https://example.com/flour
    """
}
