import SwiftUI

struct GuideTopic: Identifiable {
    let id = UUID()
    let title: String
    let icon: String
    let body: String
}

enum Guide {
    static let topics: [GuideTopic] = [
        GuideTopic(title: "Before you start", icon: "wrench.and.screwdriver", body: """
        **You'll need**
        • **A tuning lever (hammer)** that fits your piano's pins. Most modern pianos use a #2 star tip.
        • **Mutes**: rubber wedges or a felt strip, so you hear one string at a time.
        • A **quiet room**. Fans, traffic and conversation make readings jumpy.

        **Quick start**
        1. Put the phone on the music desk or inside the piano, close to the strings.
        2. Play **A4** (the A just above middle C) firmly and let it ring.
        3. Turn the pin until the needle is in the **green** zone and the stripes stand still.

        **Stay safe**
        • Never pull a string far above its target. Strings break when overtightened.
        • Very old pianos with loose pins may not hold a tuning; that's a job for a technician.
        • Wear eye protection when working on old strings.

        Expect your first full tuning to take several hours.
        """),
        GuideTopic(title: "Reading the display", icon: "gauge.with.needle", body: """
        **Needle**: left of centre is flat (too low), right is sharp (too high). The scale is magnified near the centre so small errors are easy to see.

        **Colours**: amber is flat, blue is sharp, green is in tune (within 1 cent). A **cent** is 1/100 of a semitone; most people can't hear under about 2 cents.

        **Stripes**: the most sensitive indicator. They drift **left when flat**, **right when sharp**, and stand still when you're there.

        **Steady readings**: a note's pitch drifts as it rings, so the app reads every strike at the same moment and holds that value ("cents · steady"). A grey marker on the gauge shows it while the needle keeps moving. Strike again for a fresh reading. Turn it off in the **•••** menu.

        **Auto or locked**: the app recognises each note by itself. If it picks the wrong one, tap the key on the keyboard strip to lock it, and tap **Auto-detect** to go back.

        **Also**: the speaker button plays the target pitch; **Big display** (in **•••**) shows a huge readout you can see from the pins; turn the phone sideways for the landscape layout.
        """),
        GuideTopic(title: "Turning the pin", icon: "arrow.clockwise", body: """
        • **Clockwise raises** the pitch, **counter-clockwise lowers** it.
        • Make tiny movements; often you barely need to move the lever at all.
        • **Approach from below.** If a note is sharp, lower it slightly past the target, then bring it back up. A pin that ends on an upward movement stays put.
        • Keep the lever close to vertical and don't bend the pin. Firm, controlled pressure beats force.

        **Pin check**
        A pin can look right but spring back later. After a note is in tune, choose **Check the pin** in the **•••** menu (or turn it on in guided tuning) and strike the key **hard three times**. The app checks the pitch stays put. If it slipped, retune and finish with a tiny upward movement, then release the pressure gently.
        """),
        GuideTopic(title: "Unisons", icon: "circle.dashed", body: """
        Most notes have two or three strings that must match exactly. When they don't, you hear a wavering: **beats**.

        1. Tune one string (usually the middle one) with the others muted.
        2. Switch the Tune screen to **Unison** and remove one mute.
        3. Play the note. The ring **pulses** at the beat rate.
        4. Turn the untuned string's pin very slowly. If the pulsing **slows**, keep going; if it gets **faster**, turn the other way.
        5. When the ring is still and green, the strings agree. Repeat for the third string.

        Your ear works too: a clean unison sounds smooth and singing.
        """),
        GuideTopic(title: "Measuring and pitch raise", icon: "waveform.badge.magnifyingglass", body: """
        On **My Piano**, tap **Measure this piano** and play each note when asked. **Quick** checks 30 notes (about 3 minutes); **Full** checks all 88. Measuring also teaches the app your strings, so the targets fit your piano from the first note.

        Afterwards you'll see how far off each note is and a recommendation:
        • **Normal tuning**: the piano is close to pitch.
        • **Pitch raise**: it's well below pitch. Tuning straight to pitch would leave it flat, because tightening later strings pulls earlier ones back down. A first pass from the **lowest note to the highest** sets each note slightly *past* its target (overpull). Tune all strings of each note as you go, then do a normal tuning a few days later. For the most accurate overpull, tell the app where your piano's bass bridge and struts are.
        • **Tune where it is**: for a piano very far below pitch, the app can set A4 to its current pitch so it sounds good without the strain of a big raise.
        """),
        GuideTopic(title: "Guided tuning", icon: "list.number", body: """
        Start it from **My Piano → Start guided tuning**. The app picks each note in order, tells you what to mute, and moves on by itself when the note is done. It can include unisons and pin checks as you go.

        Use **Skip** to pass over a note, **Back** to return, and **Session → Pause** to tune freely for a moment. Your place is saved, so you can resume another day.

        **Tuning without guidance?** Use the same order: A4 first, then the octave from A3 to A4, then upwards to the top, then downwards from A3 to the bottom.
        """),
        GuideTopic(title: "Your pianos and stretch", icon: "pianokeys", body: """
        Add each piano you tune from the **Pianos** menu on **My Piano**. Every piano keeps its own measurements, pitch, stretch style, progress and guided session.

        **Why stretch?** A piano string's overtones run slightly sharp because steel strings are stiff (**inharmonicity**). If octaves were tuned to an exact 2:1, their overtones would clash, so the treble is tuned a little higher and the bass a little lower. The app measures your strings as you play and fits the curve automatically; you can see it on **My Piano**.

        **Piano type** gives a starting point before anything is measured: small pianos have stiffer strings and need more stretch.

        **Stretch style**: **Gentle** (least stretch, good with other instruments), **Balanced** (recommended), or **Concert** (wide and bright, for grands).

        **Pitch (A4)**: leave it at 440 Hz unless the piano is far below pitch or you play with an ensemble using another standard.
        """),
    ]
}

struct GuideView: View {
    @AppStorage("hasOnboarded") private var hasOnboarded = true

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(Guide.topics) { topic in
                        NavigationLink {
                            ScrollView {
                                Text(.init(topic.body))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding()
                                    .lineSpacing(3)
                            }
                            .navigationTitle(topic.title)
                            .navigationBarTitleDisplayMode(.inline)
                        } label: {
                            Label(topic.title, systemImage: topic.icon)
                        }
                    }
                }
                Section {
                    Button("Show the welcome tour again") { hasOnboarded = false }
                }
            }
            .navigationTitle("Guide")
        }
    }
}
