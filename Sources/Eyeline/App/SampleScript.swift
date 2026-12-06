/// The script a new user sees before opening their own. It doubles as a tour of the format.
enum SampleScript {
    static let text = """
    ---
    title: "Your first take with Eyeline"
    section: Sample
    duration: ~2 min
    ---

    # Teaching script

    **[Slide 1 — Hello]**

    This is a sample script, and you are reading it the way you will read your own: one
    column of text, moving at a steady pace, right under the camera. Press **play**, keep
    your eyes on this line, and just talk.

    Lines that were wrapped in the file are joined back into paragraphs, so you can keep
    writing your notes the way you already do.

    **[Slide 2 — Cues are not spoken]**

    Did you see that amber marker go by? That is a **cue**. It tells you to change slide,
    and it never counts as words you have to say. If you like, Eyeline can pause at every
    cue, so you can switch slide and carry on with one key.

    *[Point at the screen]* Notes to yourself look like this: dimmed and in italics. Text
    in **bold** is a word to stress. Text like `CREATE TABLE orders` is read exactly as it
    is written, letter for letter.

    **[Screen: your browser]**

    When you move from slides to a live demo, the cue changes colour. A quick glance is
    enough to know where you should be.

    > Callouts stand apart from the script, like this one. Use them for the things you
    > must not forget to say.

    Fluffed a sentence? It happens on every take. Jump **back one paragraph**, say it
    again, and cut the bad one later.

    **[Closing]**

    That is the whole idea. Open a folder of scripts, pick a lesson, and record. Good luck
    with the first take.

    ## Resources

    - This section is not spoken, so Eyeline leaves it out of the prompter.
    """
}
