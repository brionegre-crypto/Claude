import Foundation

// More everyday foods, so a meal said in words uses known numbers instead of a guess. Same columns as FoodCatalogData.
// Home foods are rounded USDA-style values; chain items are the chains' US menu figures as listed in late 2026.
extension FoodCatalog {
    static let rawMore = """
🥚|Egg whites|egg white|3 egg whites|99|51|11|0.7|0.2|0|0.7|165|
🍖|Ham|sliced ham;deli ham|3 oz|85|120|17|2|5|0|1|1000|
🥪|Deli turkey|sliced turkey;turkey breast|3 oz|85|90|18|3|1.5|0|1|800|
🍖|Corned beef|pastrami|3 oz|85|210|15|0.5|16|0|0|830|
🥩|Ground beef|hamburger meat;minced beef;beef patty;burger patty|4 oz cooked|113|290|28|0|19|0|0|85|
🥩|Beef brisket|brisket|4 oz|113|330|30|0|23|0|0|300|
🌭|Sausage|bratwurst;italian sausage;kielbasa;brat|1 link|85|270|13|3|23|0|1|700|
🍖|Pulled pork|carnitas|4 oz|113|250|27|2|15|0|1|500|
🐟|Fried fish|fried catfish;catfish|1 fillet|150|350|27|13|20|1|0|500|
🍤|Fried shrimp|breaded shrimp;popcorn shrimp|6 pieces|100|280|15|22|15|1|1|900|
🦀|Crab cake|crab cakes|1 crab cake|85|190|13|8|12|0.5|1|480|
🧊|Tofu|firm tofu|½ block|150|180|20|4|11|2|1|20|
🌱|Tempeh|tempeh|3 oz|85|165|17|8|9|0|0|8|
🍚|Rice cake|rice cakes|1 rice cake|9|35|0.7|7|0.3|0.4|0|29|
🍚|Cauliflower rice|riced cauliflower|1 cup|107|27|2|5|0.3|2|2|30|
🍚|Jollof rice|jollof|1½ cups|300|450|9|78|12|4|7|900|
🍚|Yellow rice|spanish rice;mexican rice;rice pilaf|1 cup|200|260|5|48|6|2|2|800|
🍚|Rice pudding|arroz con leche|1 cup|200|270|7|46|7|0.5|28|150|
🌾|Couscous|cous cous|1 cup cooked|157|176|6|36|0.3|2|0|8|
🌾|Grits|cheese grits|1 cup|242|180|4|32|4|2|0|400|
🍤|Shrimp and grits|grits and shrimp|1 plate|400|560|32|42|28|2|3|1400|
🍞|Biscuit|biscuits|1 biscuit|60|210|4|27|10|1|2|560|
🥘|Biscuits and gravy|biscuit and gravy|2 biscuits + gravy|350|720|17|70|41|2|7|1900|
🍞|Cornbread|corn bread|1 piece|65|200|4|32|7|1.5|9|430|
🍞|Dinner roll|roll;bread roll|1 roll|35|100|3|17|2.5|0.8|2|170|
🍞|Garlic bread|garlic toast|1 slice|45|160|4|19|8|1|1|270|
🫓|Naan|naan bread|1 piece|90|260|9|45|5|2|3|420|
🫓|Pita|pita bread|1 pita|60|165|5|33|0.7|1.3|1|320|
🫓|Flour tortilla|tortilla|1 tortilla|49|145|4|24|3.5|1.5|1|360|
🫓|Corn tortilla|corn tortillas|1 tortilla|26|57|1.5|12|0.7|1.6|0|12|
🥞|Crepe|crepes|1 crepe|65|150|5|18|6|0.5|5|170|
🧇|French toast sticks|toast sticks|5 sticks|110|340|6|40|17|2|10|430|
🥐|Cinnamon roll|cinnamon bun|1 roll|120|420|6|62|17|2|28|480|
🥐|Danish|danish pastry;pastry|1 pastry|71|265|5|30|14|1|12|250|
🥐|Scone|scones|1 scone|100|380|7|52|16|2|16|450|
🧁|Cupcake|cupcakes|1 cupcake|85|320|3|45|15|0.7|33|230|
🍞|Banana bread|pumpkin bread;zucchini bread|1 slice|80|260|3.5|43|9|1|22|240|
🍰|Cheesecake|cheese cake|1 slice|125|400|7|32|28|0.6|27|430|
🍫|Brownie|brownies|1 brownie|60|250|3|35|12|1.5|22|160|
🍨|Ice cream cone|soft serve|1 cone|140|280|6|40|11|0.5|28|130|
🍨|Ice cream sandwich|ice cream bar|1 sandwich|63|170|3|28|6|0.5|14|140|
🥤|Milkshake|shake|16 oz|400|560|13|80|21|1|65|300|
🥧|Pumpkin pie|sweet potato pie|1 slice|155|320|6|41|15|2|22|350|
🥧|Pecan pie|pecan pie|1 slice|125|500|5|64|27|2|32|320|
🥧|Peach cobbler|cobbler;apple crisp|1 cup|220|380|4|66|12|3|40|350|
🍌|Banana pudding|banana pudding|1 cup|200|360|6|60|12|1|42|290|
🍬|Candy|gummy bears;skittles;gummies|1 small bag|57|220|1|52|1.5|0|42|20|
🍅|Salsa|pico de gallo|¼ cup|64|18|1|4|0.1|1|2|430|
🥑|Guacamole|guac|¼ cup|60|95|1.2|5|9|4|0.5|210|
🥛|Sour cream|crema|2 tbsp|24|47|0.6|1|4.6|0|1|7|
🧀|Cream cheese|cream cheese|2 tbsp|29|100|1.8|1.6|10|0|1|90|
🥛|Heavy cream|whipping cream|2 tbsp|30|100|0.8|0.8|11|0|0.8|8|
🥛|Creamer|cream;half and half;coffee creamer|2 tbsp|30|45|0.8|2|3.8|0|2|20|
🍚|Sugar|white sugar;brown sugar|1 tsp|4|16|0|4|0|0|4|0|
🍁|Maple syrup|syrup;pancake syrup|2 tbsp|40|105|0|27|0|0|24|5|
🍓|Jam|jelly;preserves|1 tbsp|20|55|0.1|14|0|0.2|10|6|
🍫|Nutella|hazelnut spread;chocolate spread|2 tbsp|37|200|2|23|12|1|21|15|
🥚|Mayonnaise|mayo;aioli|1 tbsp|14|94|0.1|0.1|10|0|0.1|88|
🍅|Ketchup|catsup|1 tbsp|17|17|0.2|4.7|0|0|3.6|150|
🌭|Mustard|yellow mustard|1 tsp|5|3|0.2|0.3|0.2|0.2|0|55|
🍖|BBQ sauce|barbecue sauce|2 tbsp|37|60|0.3|15|0.2|0.3|12|370|
🌶️|Hot sauce|sriracha|1 tsp|5|3|0|0.6|0|0|0.4|130|
🥢|Soy sauce|tamari|1 tbsp|16|9|1.3|0.8|0|0|0|880|
🥗|Vinaigrette|italian dressing;balsamic vinaigrette;balsamic dressing|2 tbsp|30|90|0|3|9|0|2|290|
🥣|Gravy|brown gravy|¼ cup|60|30|1|3|1.5|0|0|330|
🧀|Parmesan|parmesan cheese|1 tbsp|5|21|1.4|0.7|1.4|0|0|90|
🧀|Mozzarella|fresh mozzarella|1 oz|28|85|6|0.6|6.3|0|0.3|140|
🧀|Feta|feta cheese|1 oz|28|75|4|1.2|6|0|1|260|
🧀|American cheese|cheese slice;slice of cheese;cheese slices|1 slice|21|70|3.5|2|5.5|0|1|280|
🧀|Mozzarella sticks|fried mozzarella sticks|4 sticks|120|380|16|30|22|2|2|900|
🥦|Cauliflower|cauliflower|1 cup|124|30|2.3|5|0.6|2.9|2.6|19|
🌱|Asparagus|asparagus spears|1 cup|134|32|3.5|6|0.3|3|3|3|
🥬|Kale|kale|1 cup cooked|118|43|3.5|6|1.4|4.7|1.5|19|
🥬|Collard greens|collards;greens;turnip greens|1 cup|190|110|7|11|5|7|1|600|
🥬|Lettuce|romaine|1 cup|47|8|0.6|1.5|0.1|1|0.6|4|
🥬|Brussels sprouts|brussel sprouts|1 cup|156|56|4|11|0.8|4|2.7|33|
🥒|Zucchini|squash|1 cup|180|27|2|5|0.6|1.8|3|5|
🧅|Onion|onions|½ cup|58|23|0.6|5.4|0.1|1|2.5|2|
🧅|Onion rings|onion ring|8 rings|100|330|4|36|19|2|5|480|
🥒|Pickle|pickles|1 pickle|65|8|0.3|1.5|0.2|0.7|0.7|785|
🫛|Peas|green peas|1 cup|160|125|8|23|0.4|7|7|115|
🌽|Corn kernels|canned corn;creamed corn|1 cup|165|140|5|31|2|4|7|350|
🍠|Sweet potato fries|yam fries|1 cup|120|320|3|45|15|5|11|320|
🥔|Tater tots|tots|10 tots|86|170|2|22|8|2|0|370|
🥔|Potato salad|potato salad|½ cup|125|180|3.4|14|10|1.6|3|660|
🥔|Roasted potatoes|home fries;breakfast potatoes;roast potatoes|1 cup|150|210|4|32|8|3.5|2|380|
🫘|Baked beans|bbq beans|½ cup|127|140|6|27|0.5|5|10|440|
🫘|Refried beans|refried|½ cup|119|120|6|18|2|5|0.5|500|
🫘|Kidney beans|pinto beans;red beans|½ cup|88|112|7|20|0.4|6|0.3|2|
🫘|Red beans and rice|red beans with rice|1½ cups|340|470|18|72|12|13|2|1100|
🥜|Cashews|cashew nuts|1 oz|28|157|5|9|12|1|1.7|3|
🥜|Walnuts|walnut;pecans;pecan|1 oz|28|185|4|4|18|2|0.7|1|
🥜|Peanuts|peanut|1 oz|28|166|7|6|14|2.4|1.4|90|
🥜|Pistachios|pistachio|1 oz|28|160|6|8|13|3|2|0|
🥜|Trail mix|trailmix|¼ cup|38|175|5|17|11|2|12|85|
🍇|Raisins|raisin;dried cranberries|¼ cup|40|120|1|32|0.1|1.5|26|4|
🌴|Dates|date;medjool dates|2 dates|48|133|0.9|36|0.1|3.2|32|0|
🫐|Raspberries|raspberry;blackberries;blackberry|1 cup|123|64|1.5|15|0.8|8|5.4|1|
🍓|Berries|mixed berries|1 cup|150|75|1|18|0.5|5|11|2|
🍊|Grapefruit|grapefruits|½ grapefruit|123|52|0.9|13|0.2|2|8.5|0|
🍑|Plum|plums|1 plum|66|30|0.5|7.5|0.2|0.9|6.6|0|
🍈|Cantaloupe|honeydew|1 cup|160|54|1.3|13|0.3|1.4|12.6|26|
🍎|Applesauce|apple sauce|½ cup|122|52|0.2|14|0.1|1.3|11|2|
🌶️|Seaweed|nori|1 pack|5|30|1|1|2|1|0|50|
🍝|Pad thai|chicken pad thai;shrimp pad thai|1 plate|450|900|32|115|34|5|25|2100|
🍝|Chicken Alfredo|chicken fettuccine alfredo|1 plate|420|1010|50|72|56|4|4|1500|
🍝|Penne alla vodka|vodka pasta;penne vodka|1½ cups|330|590|18|74|24|5|9|900|
🍝|Spaghetti bolognese|spaghetti with meat sauce;bolognese;pasta with meat sauce|1½ cups|380|560|28|72|17|6|11|1000|
🍝|Pesto pasta|pasta with pesto|1½ cups|280|620|18|68|31|4|3|700|
🍝|Ravioli|cheese ravioli;tortellini|1 cup|240|350|14|45|12|3|6|900|
🍝|Plain pasta|plain noodles;cooked pasta;buttered noodles|1 cup cooked|140|220|8|43|1.3|2.5|0.8|1|
🍜|Instant ramen|top ramen;cup noodles;instant noodles|1 pack|85|375|8|52|15|2|2|1700|
🍲|Tomato soup|tomato bisque|1 cup|248|140|4|22|4|1.5|14|750|
🍲|Clam chowder|chowder;corn chowder|1 cup|250|240|9|22|13|2|5|900|
🍲|Broccoli cheddar soup|broccoli cheese soup|1 bowl|340|360|14|24|24|3|8|1300|
🍲|Vegetable soup|minestrone;veggie soup|1 bowl|300|140|6|24|3|5|7|900|
🍲|French onion soup|onion soup|1 bowl|300|330|16|26|18|2|7|1300|
🍲|Gumbo|chicken gumbo;seafood gumbo|1½ cups|360|420|26|34|20|3|4|1300|
🍲|Jambalaya|chicken jambalaya|1½ cups|340|490|26|52|19|3|5|1400|
🍳|Shakshuka|eggs in tomato sauce|2 eggs in sauce|350|320|17|20|19|5|12|850|
🍳|Eggs benedict|egg benedict|2 eggs|280|700|31|38|46|2|4|1500|
🍳|Quiche|quiche lorraine|1 slice|150|430|15|24|30|1|3|650|
🍛|Chicken tikka masala|tikka masala with chicken|1 cup|240|380|28|14|24|3|7|950|
🍗|Chicken parmesan|chicken parm|1 plate|350|620|45|38|31|4|9|1400|
🍗|Chicken tenders|chicken fingers;chicken tender|4 pieces|190|510|35|32|27|2|1|1300|
🍗|Fried chicken leg|chicken drumstick;chicken leg;drumsticks|1 drumstick|75|195|16|6|12|0.3|0|400|
🍗|Jerk chicken|jerk chicken|2 pieces|200|400|42|5|23|1|3|900|
🍗|Teriyaki chicken|chicken teriyaki|1 cup|200|330|36|20|11|0.5|16|1300|
🍗|General Tso's chicken|general tso chicken;sesame chicken|1 cup|200|560|24|52|28|2|24|1100|
🍗|Kung pao chicken|cashew chicken|1 cup|200|380|28|18|22|3|8|1100|
🥡|Beef and broccoli|beef with broccoli;broccoli beef|1 cup|220|300|24|15|16|3|6|1100|
🥟|Egg roll|egg rolls|1 egg roll|90|210|7|24|10|2|3|440|
🥟|Spring roll|spring rolls;summer roll|1 roll|80|110|4|17|3|1|2|250|
🥟|Samosa|samosas|1 samosa|100|260|5|28|14|3|2|420|
🥟|Empanada|empanadas;beef patty pastry|1 empanada|120|340|12|32|18|2|2|520|
🫔|Tamale|tamales|1 tamale|140|280|10|28|14|3|2|600|
🌯|Enchiladas|enchilada|2 enchiladas|280|520|26|42|28|6|6|1300|
🌮|Taquitos|taquito;flautas|3 taquitos|130|360|14|34|18|3|1|650|
🌮|Taco salad|taco salad|1 bowl|400|650|30|48|38|10|8|1400|
🌮|Al pastor tacos|al pastor taco;street tacos;street taco;carnitas tacos;carne asada tacos|2 street tacos|180|360|20|34|16|4|5|700|
🌮|Fish tacos|fish taco;shrimp tacos|2 tacos|240|480|22|44|24|5|5|900|
🌯|Bean and cheese burrito|bean burrito|1 burrito|200|400|15|56|13|9|3|1050|
🌯|Fajitas|chicken fajitas;steak fajitas|2 fajitas|300|500|34|46|20|5|6|1200|
🥪|Tuna sandwich|tuna salad sandwich|1 sandwich|220|430|24|38|20|3|5|850|
🥪|Tuna melt|tuna melt sandwich|1 sandwich|230|560|32|36|32|2.5|5|1200|
🥪|Chicken salad sandwich|chicken salad on bread|1 sandwich|230|480|26|38|25|3|6|900|
🥪|Egg salad sandwich|egg salad on toast|1 sandwich|210|450|17|34|27|2|5|780|
🥪|Philly cheesesteak|cheesesteak;philly|1 sandwich|330|780|42|60|40|3|7|1600|
🥪|Italian sub|italian hoagie;hoagie|6-inch sub|270|520|24|46|26|3|7|1650|
🥪|Meatball sub|meatball sandwich|6-inch sub|300|560|26|60|24|5|12|1500|
🥪|Reuben sandwich|reuben|1 sandwich|300|680|34|42|42|4|8|2000|
🌭|Corn dog|corn dogs|1 corn dog|85|240|7|26|12|1|7|600|
🍔|Veggie burger|veggie patty;black bean burger|1 burger|200|400|19|45|16|7|8|850|
🍔|Double cheeseburger|double burger;double hamburger|1 burger|260|750|46|40|44|2|9|1350|
🍕|Pizza, veggie|veggie pizza;vegetable pizza;mushroom pizza|2 slices|230|540|23|70|19|5|9|1200|
🍕|Pizza, sausage|sausage pizza;meat lovers pizza;supreme pizza|2 slices|240|680|29|70|32|4|8|1600|
🐟|Tilapia|baked tilapia;cod fillet|1 fillet|120|155|31|0|3.2|0|0|70|
🐟|Smoked salmon|lox|2 oz|57|67|10|0|2.5|0|0|450|
🥗|Quinoa salad|quinoa bowl|1 cup|200|280|9|36|12|5|3|450|
🥗|Chicken salad, mayo style|chicken salad with mayo|½ cup|100|210|15|3|16|0.4|2|360|
🥣|Yogurt parfait|parfait;yogurt with granola and berries|1 cup|250|300|11|50|7|4|28|130|
🥣|Cream of wheat|farina|1 cup cooked|240|130|4|27|0.5|1.5|0|140|
🥤|Chocolate milk|choc milk|1 cup|250|190|8|27|6|1|24|150|
🥤|Hot chocolate|hot cocoa;cocoa|12 oz|355|290|10|40|10|2|34|170|
🥤|Coconut water|coco water|1 cup|240|45|1|10|0|0|9|60|
🥤|Lemonade|pink lemonade|12 oz|355|150|0|40|0|0|38|15|
🥤|Sweet tea|iced sweet tea|16 oz|473|140|0|36|0|0|35|15|
🥤|Apple juice|cranberry juice;grape juice|1 cup|248|115|0.3|28|0.3|0.5|24|10|
☕|Oat milk latte|latte with oat milk|16 oz|473|210|4|32|8|3|14|180|
☕|Vanilla latte|flavored latte;caramel latte|16 oz|473|250|12|37|6|0|35|150|
☕|Iced latte|iced caffe latte|16 oz|473|130|8|13|4.5|0|11|115|
🍵|Matcha latte|matcha|16 oz|473|220|11|31|6|1|28|160|
🍵|Chai latte|chai;chai tea latte|16 oz|473|240|8|45|4.5|0|42|115|
☕|Espresso|double espresso|1 shot|30|5|0|1|0|0|0|5|
🥃|Liquor shot|whiskey;vodka;tequila;rum;gin;bourbon;shot of whiskey;shot of tequila;shot of vodka|1 shot|44|97|0|0|0|0|0|0|
🥤|Hard seltzer|white claw|12 oz can|355|100|0|2|0|0|2|20|
🍺|Light beer|bud light;coors light;michelob ultra|12 oz|355|103|0.9|6|0|0|0|14|
🍔|Big Mac|mcdonalds big mac;mcdonald's big mac|1 burger|215|580|25|45|34|3|7|1060|
🍔|Quarter Pounder with Cheese|quarter pounder;mcdonalds quarter pounder|1 burger|200|520|30|42|26|2|10|1140|
🍔|McChicken|mcdonalds mcchicken|1 sandwich|147|390|14|38|21|1|5|560|
🥪|Egg McMuffin|mcdonalds egg mcmuffin|1 sandwich|137|310|17|30|13|2|3|770|
🍗|Chicken McNuggets|mcnuggets;chicken mcnugget;mcnugget|10 pieces|162|410|23|26|24|1|0|850|
🍔|Whopper|burger king whopper|1 burger|290|670|31|54|40|2|11|980|
🍔|Popeyes chicken sandwich|popeyes sandwich;popeyes spicy chicken sandwich|1 sandwich|230|700|28|50|42|2|8|1440|
🍔|Chick-fil-A sandwich|chick fil a sandwich;chick fil a chicken sandwich;chickfila sandwich|1 sandwich|183|420|29|41|18|1|6|1400|
🍗|Chick-fil-A nuggets|chick fil a nuggets;chickfila nuggets|8 pieces|113|250|27|11|11|0|1|1210|
🍟|Waffle fries|waffle potato fries;chick fil a fries;chick fil a waffle fries|medium|125|420|5|45|24|5|1|240|
🌮|Crunchwrap Supreme|crunchwrap;taco bell crunchwrap|1 crunchwrap|254|530|16|71|21|6|6|1200|
🌮|Crunchy taco|taco bell taco;hard shell taco;taco bell crunchy taco|1 taco|78|170|8|13|9|3|1|310|
🌯|Burrito, loaded|chipotle burrito;chipotle chicken burrito;chipotle steak burrito;loaded burrito|1 burrito|560|975|55|110|33|13|5|2200|
☕|Caramel macchiato|starbucks caramel macchiato|16 oz|473|250|10|35|7|0|33|150|
☕|Caramel frappuccino|caramel frap|16 oz|473|380|4|55|16|0|54|230|
🥧|Chicken pot pie|pot pie;turkey pot pie|1 pie|280|580|19|52|33|3|6|1000|
🍟|Poutine|poutine fries|1 plate|400|740|22|75|39|6|2|1500|
🍌|Mofongo|mofongo de camarones|1 plate|350|600|14|75|28|6|4|1200|
🥘|Beef stroganoff|stroganoff;beef stroganoff with noodles;beef stroganoff with egg noodles|1½ cups|350|580|32|44|31|3|5|1050|
🥘|Chicken and dumplings|chicken n dumplings|1½ cups|360|400|28|38|15|2|4|1200|
🥩|Bulgogi|beef bulgogi;korean beef|1 cup|180|340|28|16|18|1|11|900|
🍲|Oxtail stew|oxtail;oxtails|1½ cups|340|550|42|16|35|3|5|1000|
🍣|Avocado roll|cucumber roll;vegetable roll;veggie roll|6 pieces|140|200|4|33|6|4|2|350|
🍣|Spicy tuna roll|tuna roll;salmon roll|8 pieces|210|320|18|42|9|2|5|650|
🍣|Shrimp tempura roll|tempura roll;dragon roll;rainbow roll|8 pieces|240|480|16|62|19|4|9|1000|
🥪|Roast beef sandwich|roast beef on a bun;french dip;arbys roast beef sandwich;arby's roast beef sandwich|1 sandwich|190|400|26|38|16|2|5|1100|
🥘|Tuna casserole|tuna noodle casserole|1 cup|240|380|20|36|17|3|4|900|
🥘|Green bean casserole|green bean casserole|1 cup|200|220|5|20|14|4|5|850|
🫑|Stuffed peppers|stuffed pepper;stuffed bell pepper|1 stuffed pepper|270|330|19|28|16|4|8|750|
🥖|Banh mi|bahn mi;vietnamese sandwich|1 sandwich|260|540|26|62|20|4|8|1300|
🍚|Biryani|chicken biryani;lamb biryani;beef biryani|1½ cups|320|520|26|62|18|3|4|1050|
🦞|Lobster roll|crab roll|1 roll|200|450|24|34|24|2|5|950|
🍆|Moussaka|musaka|1 piece|300|480|24|26|31|6|9|850|
🍆|Eggplant parmesan|eggplant parm|1 piece|300|490|18|42|28|7|11|1100|
🍌|Fried plantains|plantains;maduros;tostones;plantain|1 cup|150|330|2|52|14|4|22|150|
🍚|Bibimbap|dolsot bibimbap|1 bowl|450|580|26|80|17|7|10|1200|
🌽|Elote|mexican street corn;street corn;esquites|1 ear|170|300|8|28|19|3|7|500|
🌮|Birria tacos|birria taco;quesabirria|3 tacos|300|640|36|44|35|5|4|1300|
🥬|Kimchi|kimchee|½ cup|75|18|1|3|0.4|1.5|1|500|
🥘|Shepherd's pie|cottage pie|1½ cups|340|430|24|36|21|5|5|900|
🫘|Black-eyed peas|black eyed peas|1 cup|170|200|13|35|1|11|5|400|
🍠|Candied yams|sweet potato casserole;candied sweet potatoes|½ cup|130|230|2|46|5|3|28|150|
🍞|Hush puppies|hushpuppies;hush puppy|5 hush puppies|110|370|8|50|15|3|3|730|
🍟|Chili cheese fries|loaded fries;cheese fries;bacon cheese fries|1 plate|300|720|22|68|40|7|3|1500|
🌭|Chili dog|chili cheese dog|1 chili dog|170|430|18|32|26|3|6|1150|
🫓|Chicken quesadilla|steak quesadilla|1 quesadilla|220|600|36|40|32|3|3|1300|
🥯|Bagel with lox|bagel and lox;lox bagel;salmon bagel|1 bagel|190|460|22|58|16|2|7|1100|
🍱|Spam musubi|musubi|1 musubi|110|250|7|32|10|0.5|4|700|
🍛|Chana masala|chickpea curry;chole|1 cup|240|290|12|42|9|11|7|800|
🍛|Palak paneer|saag paneer;saag|1 cup|240|330|16|14|24|5|5|850|
🍛|Thai curry|green curry;red curry;panang curry;massaman curry|1½ cups|360|460|26|20|31|4|10|1100|
🍜|Drunken noodles|pad kee mao;pad see ew|1 plate|430|780|34|92|29|4|14|2000|
🍜|Udon|udon soup;soba noodles;soba|1 bowl|500|420|15|75|6|4|7|1700|
🍲|Tortilla soup|chicken tortilla soup|1 bowl|350|310|19|28|14|5|5|1200|
🍲|Potato soup|loaded potato soup;baked potato soup|1 bowl|340|400|13|38|22|3|6|1200|
🥗|Kale salad|spring salad;spinach salad;house salad|1 bowl|200|180|5|14|12|4|6|300|
🥗|Caprese salad|caprese|1 plate|220|290|16|7|22|1.5|5|400|
🍳|Breakfast tacos|breakfast taco|2 tacos|220|430|20|34|24|3|3|900|
🥣|Smoothie bowl|pitaya bowl|1 bowl|350|400|8|75|9|10|45|50|
🍖|Meatballs|swedish meatballs;turkey meatballs|4 meatballs|115|280|18|9|19|1|2|600|
🍖|Lamb chop|lamb chops;lamb|2 lamb chops|150|380|35|0|26|0|0|110|
🦆|Duck|duck breast;peking duck|4 oz|113|300|22|0|23|0|0|80|
🦞|Lobster|crab;crab legs;lobster tail|4 oz|113|110|23|0|1|0|0|480|
🦪|Clams|mussels;oysters;scallops|4 oz|113|125|19|6|2.5|0|0|500|
🥩|Beef jerky|jerky|1 oz|28|105|10|5|5|0.4|4|500|
"""
}
