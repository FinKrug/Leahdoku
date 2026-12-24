--!strict
-- Same Brain prompts. Pure data (no Roblox APIs).
--
-- Each day both players get the same 5 prompts, picked from `general` + `personal` (see
-- SameBrainLogic.promptsForDay). A good prompt is open, wholesome and has lots of possible
-- answers, so matching each other feels like a little win.
--
-- Finley: add your own prompts about the two of you in `personal` below (uncomment the examples
-- or write new ones). They're mixed into the daily rotation automatically. Keep each one under
-- 60 characters and don't repeat a prompt that's already in the list (a test checks this).
-- Note: adding or removing prompts reshuffles the upcoming days' prompts (both players still
-- get the same ones), so it's best to edit this before a day starts, not halfway through it.

local SameBrainPrompts = {}

SameBrainPrompts.general = {
	-- Food and drinks
	"Name a fruit",
	"A pizza topping",
	"A breakfast food",
	"An ice cream flavor",
	"A type of candy",
	"A vegetable",
	"Something you put on a burger",
	"A type of pasta",
	"A fast food restaurant",
	"A snack you'd bring to the movies",
	"A kind of cookie",
	"Something you'd order at a coffee shop",
	"A breakfast cereal",
	"A kind of soup",
	"A kind of sandwich",
	"A type of cheese",
	"A dessert",
	"Something you dip in ketchup",
	"A crunchy food",
	"A spicy food",
	"A topping for pancakes",
	"A food you eat with chopsticks",
	"Something you'd put in a smoothie",
	"A Thanksgiving food",
	"A Christmas treat",
	"A boba tea flavor",
	"Something you'd bring to a picnic",
	"Something made from potatoes",
	"A type of bread",
	"A flavor of chips",
	"A Mexican food",
	"Something you'd order at a sushi place",
	"A yellow food",
	"A gas station snack",
	"A kind of sauce",
	"A kind of nut",
	"A kind of berry",
	"A pie flavor",
	"A kind of cake",
	"A road trip snack",
	"A food at the fair",
	"A red fruit",
	"Something you'd find in a bakery",
	"Something at a farmers market",
	"A drink you'd have at a party",

	-- Animals
	"An animal at the zoo",
	"A farm animal",
	"A sea creature",
	"A bird",
	"A bug",
	"A dog breed",
	"A small pet",
	"A fluffy animal",
	"An animal that hops",
	"An animal with stripes",
	"An animal in the jungle",
	"A baby animal",
	"An animal that lives where it's cold",
	"An animal that comes out at night",
	"A dinosaur",
	"An animal you'd want as a pet",
	"A green animal",
	"A wild cat",
	"An animal that swims",
	"A sound an animal makes",
	"Something with a tail",
	"Something that flies (not a bird)",
	"A good name for a cat",
	"A good name for a dog",
	"A word that describes a puppy",

	-- Characters, movies and games
	"A Pokémon",
	"A Chiikawa character",
	"A Disney movie",
	"A Disney princess",
	"A Pixar movie",
	"A Sanrio character",
	"A Mario character",
	"A cartoon character",
	"A superhero",
	"A movie villain",
	"A Studio Ghibli movie",
	"A Christmas movie",
	"A fairy tale",
	"An animated movie",
	"A video game",
	"A Nintendo game",
	"A board game",
	"A card game",
	"A Disney sidekick",
	"A Toy Story character",
	"A Winnie the Pooh character",
	"A Harry Potter character",
	"A movie with a talking animal",
	"A Pokémon type",
	"A Pokémon you'd want as a pet",
	"A Nintendo character",
	"Something in Minecraft",
	"A Roblox game",
	"A Sesame Street character",
	"A Shrek character",
	"A magical creature",
	"Something a wizard would have",
	"Something a pirate would have",
	"Something in a castle",
	"A superpower you'd want",

	-- Places and things
	"Something you'd find at a beach",
	"Something in a kitchen",
	"Something in a bathroom",
	"Something in a classroom",
	"Something in a backpack",
	"Something you'd find in a purse",
	"Something at a birthday party",
	"A ride at an amusement park",
	"A place to go on a date",
	"A country you'd love to visit",
	"A US state",
	"A city you'd love to visit",
	"Something in the sky",
	"Something in space",
	"A store at the mall",
	"Something on a grocery list",
	"Something in the fridge",
	"Something you'd take camping",
	"Something you pack for a vacation",
	"Something at an airport",
	"Something on a farm",
	"Something in a garden",
	"A room in a house",
	"Something in a toy store",
	"Something at the movie theater",
	"Something you'd see at a wedding",
	"Something at a sleepover",
	"Something in a forest",
	"A theme park",
	"Something Texas is known for",
	"Something Utah is known for",
	"A kitchen appliance",
	"Something in a toolbox",
	"Something you use to clean",
	"Something you'd find in a junk drawer",
	"A prize you'd win at a carnival",
	"Something you'd see at a concert",

	-- Colors and feelings of things
	"Something pink",
	"Something red",
	"Something yellow",
	"Something green",
	"Something blue",
	"Something purple",
	"Something orange",
	"Something white",
	"Something soft",
	"Something sparkly",
	"Something round",
	"Something sticky",
	"Something cold",
	"Something hot",
	"Something tiny",
	"Something squishy",
	"Something that smells good",
	"Something fluffy",
	"Something loud",
	"Something that bounces",
	"Something with wheels",
	"Something with buttons",
	"Something heart-shaped",
	"Something that glows",
	"Something that melts",
	"Something cozy",
	"Something that comes in pairs",
	"Something that floats",
	"Something with a lid",

	-- Holidays and seasons
	"Something you see at Christmas",
	"A Christmas song",
	"A Halloween costume",
	"Something that reminds you of winter",
	"Something that reminds you of summer",
	"Something that reminds you of fall",
	"Something you'd find in a stocking",
	"A Valentine's Day gift",
	"Something you'd see at Easter",
	"Something to do on a snow day",
	"A holiday",
	"Something on a Christmas tree",
	"Something at a Fourth of July cookout",

	-- Everyday life and words
	"A sport",
	"A hobby",
	"A job",
	"A musical instrument",
	"A school subject",
	"A type of shoe",
	"A piece of clothing",
	"Something you wear on your head",
	"A type of flower",
	"A type of tree",
	"A kind of weather",
	"A car brand",
	"Something to do on a lazy Sunday",
	"Something you do before bed",
	"Something you do in the morning",
	"A word that means happy",
	"A word that rhymes with cat",
	"A word that starts with B",
	"A dance move",
	"A type of music",
	"A planet",
	"A shape",
	"A number between 1 and 10",
	"A color of the rainbow",
	"A day of the week",
	"A month",
	"A zodiac sign",
	"A letter of the alphabet",
	"A gemstone",
	"Something in a makeup bag",
	"A nail polish color",
	"A school supply",
	"Something people collect",
	"A crayon color",
	"A cute nickname for someone you love",
	"A word that means awesome",
	"A song everyone knows the words to",
}

-- Prompts about the two of you. Leave it empty or add your own; they join the daily mix.
-- Uncomment (remove the "--") any example you like, or write new ones the same way.
local personal: { string } = {
	-- "Somewhere we should travel together",
	-- "A snack Leah always wants",
	-- "Something Finley says all the time",
	-- "Our dogs' favorite thing",
	-- "The best date we've been on",
}
SameBrainPrompts.personal = personal

-- Special days: these 5 prompts replace the usual pick on that exact day. They aren't part of
-- the daily mix, so adding a day here doesn't reshuffle any other day. Give each day exactly 5
-- prompts that aren't used anywhere else (a test checks this).
local special: { [string]: { string } } = {
	["2026-12-25"] = {
		"One of Santa's reindeer",
		"A Christmas drink",
		"Something you'd put on a snowman",
		"A Christmas movie character",
		"Something you do on Christmas morning",
	},
}
SameBrainPrompts.special = special

-- Practice round (not part of the daily mix): the built-in "sample brain" answers. For the first
-- prompt any of `answers` counts as the sample's answer, so a common guess shows a match.
SameBrainPrompts.practice = {
	{
		prompt = "Name a fruit",
		answers = {
			"Strawberry",
			"Banana",
			"Apple",
			"Watermelon",
			"Mango",
			"Orange",
			"Grape",
			"Pineapple",
			"Cherry",
			"Peach",
		},
	},
	{
		prompt = "Something you'd find at a beach",
		answers = { "Seashell" },
	},
}

-- The daily mix, in a stable order: general first, then personal (no special-day prompts).
function SameBrainPrompts.all(): { string }
	local out = table.clone(SameBrainPrompts.general)
	for _, p in SameBrainPrompts.personal do
		table.insert(out, p)
	end
	return out
end

return SameBrainPrompts
