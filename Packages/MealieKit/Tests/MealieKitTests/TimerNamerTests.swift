import Testing
@testable import MealieKit

@Suite struct TimerNamerTests {
    private func names(_ text: String, _ foods: [String] = [], heading: String? = nil) -> [String?] {
        StepTimerParser.timers(in: text).map { TimerNamer.name(for: $0, in: text, heading: heading, foods: foods) }
    }

    @Test func englishSteps() {
        #expect(names("Heat the **olive oil** in a large pot over medium heat. Add the onion and carrot and cook for 8 minutes, stirring, until soft.",
                      ["olive oil", "onion", "carrot"]) == ["Cook onion"])
        #expect(names("Stir in the garlic, cumin and smoked paprika and cook for 1 minute until fragrant.",
                      ["garlic", "cumin", "smoked paprika"]) == ["Cook garlic"])
        #expect(names("Add the lentils, tomatoes and stock. Bring to a boil, then reduce the heat and simmer for 20 minutes, until the lentils have broken down.",
                      ["red lentils", "chopped tomatoes", "vegetable stock"]) == ["Simmer red lentils"])
        #expect(names("Roll the dough into a thin round and let it rest for 10 minutes.") == ["Rest dough"])
    }
    @Test func danishSteps() {
        #expect(names("Bland krydderierne. Gnid kyllingelårene med blandingen og lad dem stå i 15 minutter ved stuetemperatur.",
                      ["kyllingelår"]) == ["Lad kyllingelår stå"])
        #expect(names("Læg kyllingelårene oven på, hæld bouillonen over og bag i 1 time og 15 minutter, til kødet er gennemstegt.",
                      ["kyllingelår", "bouillon"]) == ["Bag kyllingelår"])
        #expect(names("lad kyllingen hvile i 5 minutter inden servering", ["kylling"]) == ["Lad kylling hvile"])
        #expect(names("Stil dejen til side og lad den hæve i 1 time.") == ["Lad dej hæve"])
        #expect(names("Lad bollerne køle af i 20 minutter.") == ["Lad boller køle af"])
        #expect(names("Sæt bønnerne i blød i 8 timer.", ["bønner"]) == ["Læg bønner i blød"])
    }
    @Test func eachDurationGetsItsOwnName() {
        #expect(names("Fry the onions for 5 minutes. Then bake the bread for 30 minutes.", ["onion", "onions"]) == ["Fry onions", "Bake bread"])
    }
    @Test func actionAfterTheDuration() {
        #expect(names("In 10 minutes the rice will be cooked.", ["rice"]) == ["Cook rice"])
        #expect(names("I 10 minutter skal risen koge.", ["ris"]) == ["Kog ris"])
    }
    @Test func sentences() {
        #expect(names("Bag kagen i ca. 15 min. ved 200 grader.") == ["Bag kage"])
        #expect(names("Steg løget i 5 min. og tilsæt fløden", ["løg"]) == ["Steg løg"])
        #expect(names("Cook the rice\nLeave for 5 minutes", ["rice"]) == [nil])
        #expect(names("Simmer for 1.5 hours.") == ["Simmer"])
    }
    @Test func previousSentenceOnlyWhenNoneInThisOne() {
        #expect(names("Add the onion and then the garlic. Fry for 2 minutes.", ["onion", "garlic"]) == ["Fry garlic"])
        #expect(names("Add the onion. Stir well. Fry for 2 minutes.", ["onion"]) == ["Fry"])
    }
    @Test func englishTraps() {
        #expect(names("Add the brown sugar and leave for 5 minutes.") == [nil])
        #expect(names("Add the rest of the butter for 2 minutes.") == [nil])
        #expect(names("Mix in a stand mixer for 5 minutes.") == [nil])
        #expect(names("Keep over medium heat for 5 minutes.") == [nil])
        #expect(names("Reduce the heat and leave for 5 minutes.") == [nil])
        #expect(names("Put on a baking sheet for 5 minutes.") == [nil])
        #expect(names("Check the cook's notes after 5 minutes.") == [nil])
        #expect(names("Cook, stirring, for 5 minutes.") == ["Cook"])
    }
    @Test func danishTraps() {
        #expect(names("Stil den bag ved ovnen i 10 minutter.") == [nil])
        #expect(names("Kog pastaen som der står på pakken i 10 minutter.", ["pasta"]) == ["Kog pasta"])
        #expect(names("Sæt over ved lav varme i 10 minutter.") == [nil])
        #expect(names("Læg på en rist i 10 minutter.") == [nil])
        #expect(names("Det er stadig lunt efter 10 minutter.") == [nil])
    }
    @Test func foods() {
        #expect(names("Simmer the sauce for 5 minutes.", ["soy sauce"]) == ["Simmer sauce"])
        #expect(names("Fry the spring onions for 2 minutes.", ["onion", "spring onion"]) == ["Fry spring onion"])
        #expect(names("Steam the pears for 5 minutes.", ["pea"]) == ["Steam"])
        #expect(names("Boil the Pasta for 9 minutes.", ["Pasta"]) == ["Boil pasta"])
        #expect(names("Refrigerate the marinated chicken thighs for 2 hours.", ["boneless skinless chicken thighs"]) == ["Refrigerate"])
    }
    @Test func whatIsCookedRatherThanWhatIsAdded() {
        #expect(names("Add the salt and simmer the sauce for 10 minutes.", ["salt"]) == ["Simmer sauce"])
        #expect(names("Heat the oil and fry the onions for 5 minutes.", ["olive oil", "onions"]) == ["Fry onions"])
        #expect(names("Kom olivenolie og salt i og steg i 5 minutter.", ["olivenolie", "salt"]) == ["Steg"])
        #expect(names("Brown the butter for 3 minutes.", ["butter"]) == ["Brown butter"])
        #expect(names("Tilsæt løg og svits kødet i 5 minutter.", ["løg", "hakket kød"]) == ["Svits kød"])
    }
    @Test func headingWithoutAction() {
        #expect(names("Leave for 5 minutes.", heading: " The topping ") == ["The topping"])
        #expect(names("Leave for 5 minutes.", heading: "A very long heading that will not fit") == [nil])
        #expect(names("Leave for 5 minutes.", heading: "") == [nil])
    }
}
