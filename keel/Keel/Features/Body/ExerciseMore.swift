import Foundation

// MARK: - More exercises, and how to do them
//
// Names, muscles and steps come from Free Exercise DB (github.com/yuhonas/free-exercise-db), released into the public
// domain under the Unlicense. Its photos aren't used: their copyright isn't clear.
// The steps live in ExerciseSteps.json and are only read when you open an exercise.

enum ExerciseMore {
    /// "Name|Equipment|primary,primary|secondary,secondary", the same shape as ExerciseLibrary.
    static let raw = """
    3/4 Sit-Up|Bodyweight|abs|
    90/90 Hamstring|Mobility|hamstrings|calves
    Adductor|Mobility|hips|
    Adductor/Groin|Mobility|hips|
    Advanced Kettlebell Windmill|Kettlebell|abs|glutes,hamstrings,shoulders
    All Fours Quad Stretch|Mobility|quads|
    Alternate Hammer Curl|Dumbbell|biceps|forearms
    Alternate Heel Touchers|Bodyweight|abs|
    Alternate Incline Dumbbell Curl|Dumbbell|biceps|forearms
    Alternate Leg Diagonal Bound|Bodyweight|quads|hips,calves,glutes,hamstrings
    Alternating Cable Shoulder Press|Cable|shoulders|triceps
    Alternating Deltoid Raise|Dumbbell|shoulders|
    Alternating Floor Press|Kettlebell|chest|abs,shoulders,triceps
    Alternating Hang Clean|Kettlebell|hamstrings|biceps,calves,forearms,glutes,lowerBack,upperBack
    Alternating Hanging Knee Raises|Bodyweight|abs|
    Alternating Kettlebell Press|Kettlebell|shoulders|triceps
    Alternating Kettlebell Row|Kettlebell|upperBack|biceps,lats
    Alternating Renegade Row|Kettlebell|upperBack|abs,biceps,chest,lats,triceps
    Alternating Split Squat Jumps|Bodyweight|hamstrings|calves,glutes,quads
    Ankle On The Knee|Mobility|glutes|
    Anterior Tibialis Foam Rolling|Mobility|calves|
    Anti-Gravity Press|Barbell|shoulders|upperBack,triceps
    Aqua Jogging|Cardio|quads|hamstrings,calves
    Around The Worlds|Dumbbell|chest|shoulders
    Assault Runner|Cardio|quads|hamstrings,calves,glutes
    Atlas Stone Trainer|Other|lowerBack|biceps,forearms,glutes,hamstrings,quads
    Atlas Stones|Other|lowerBack|abs,hips,biceps,calves,forearms,glutes,hamstrings,upperBack,quads
    Back Flyes - With Bands|Band|shoulders|upperBack,triceps
    Backward Drag|Other|quads|calves,forearms,glutes,hamstrings,lowerBack
    Backward Medicine Ball Throw|Other|shoulders|
    Balance Board|Other|calves|hamstrings,quads
    Ball Leg Curl|Other|hamstrings|calves,glutes
    Band Assisted Pull-Up|Other|lats|abs,forearms,upperBack
    Band Good Morning|Band|hamstrings|glutes,lowerBack
    Band Good Morning (Pull Through)|Band|hamstrings|glutes,lowerBack
    Band Hip Adductions|Band|hips|
    Band Skull Crusher|Band|triceps|
    Barbell Ab Rollout|Barbell|abs|lowerBack,shoulders
    Barbell Ab Rollout - On Knees|Barbell|abs|lowerBack,shoulders
    Barbell Curls Lying Against An Incline|Barbell|biceps|
    Barbell Glute Bridge|Barbell|glutes|calves,hamstrings
    Barbell Guillotine Bench Press|Barbell|chest|shoulders,triceps
    Barbell Hack Squat|Barbell|quads|calves,forearms,hamstrings
    Barbell Incline Shoulder Raise|Barbell|shoulders|chest
    Barbell Rear Delt Row|Barbell|shoulders|biceps,lats,upperBack
    Barbell Rollout from Bench|Barbell|abs|glutes,hamstrings,lats,shoulders
    Barbell Seated Calf Raise|Barbell|calves|
    Barbell Side Bend|Barbell|abs|lowerBack
    Barbell Side Split Squat|Barbell|quads|calves,hamstrings,lowerBack
    Barbell Squat To A Bench|Barbell|quads|calves,glutes,hamstrings,lowerBack
    Bear Crawl Sled Drags|Other|quads|calves,glutes,hamstrings
    Behind Head Chest Stretch|Mobility|chest|shoulders
    Bench Jump|Bodyweight|quads|calves,glutes,hamstrings
    Bench Press - Powerlifting|Barbell|triceps|chest,forearms,lats,shoulders
    Bench Press - With Bands|Band|chest|shoulders,triceps
    Bench Press with Chains|Barbell|triceps|chest,lats,shoulders
    Bench Sprint|Other|quads|calves,glutes,hamstrings
    Bent Over Dumbbell Rear Delt Raise With Head On Bench|Dumbbell|shoulders|
    Bent Over Low-Pulley Side Lateral|Cable|shoulders|lowerBack,upperBack
    Bent Over One-Arm Long Bar Row|Barbell|upperBack|biceps,lats,lowerBack
    Bent Over Two-Arm Long Bar Row|Barbell|upperBack|biceps,lats
    Bent Over Two-Dumbbell Row|Dumbbell|upperBack|biceps,lats,shoulders
    Bent Over Two-Dumbbell Row With Palms In|Dumbbell|upperBack|biceps,lats
    Bent Press|Kettlebell|abs|glutes,hamstrings,lowerBack,quads,shoulders,triceps
    Bent-Arm Barbell Pullover|Barbell|lats|chest,shoulders,triceps
    Bent-Knee Hip Raise|Bodyweight|abs|
    Bicycling|Cardio|quads|calves,glutes,hamstrings
    Board Press|Barbell|triceps|chest,forearms,lats,shoulders
    Body Tricep Press|Bodyweight|triceps|
    Body-Up|Bodyweight|triceps|abs,forearms
    Bodyweight Flyes|Barbell|chest|abs,shoulders,triceps
    Bodyweight Mid Row|Other|upperBack|biceps,lats
    Bodyweight Walking Lunge|Bodyweight|quads|calves,glutes,hamstrings
    Bosu Ball Cable Crunch With Side Bends|Cable|abs|
    Bottoms Up|Bodyweight|abs|
    Bottoms-Up Clean From The Hang Position|Kettlebell|forearms|biceps,shoulders
    Box Jump (Multiple Response)|Other|hamstrings|hips,calves,glutes,quads
    Box Skip|Other|hamstrings|hips,calves,glutes,quads
    Box Squat with Bands|Barbell|quads|hips,calves,glutes,hamstrings,lowerBack
    Box Squat with Chains|Barbell|quads|hips,calves,glutes,hamstrings,lowerBack
    Brachialis Foam Rolling|Mobility|biceps|
    Bradford/Rocky Presses|Barbell|shoulders|triceps
    Burpees|Cardio|quads|chest,shoulders,abs,hamstrings,calves
    Butt-Ups|Bodyweight|abs|
    Cable Deadlifts|Cable|quads|forearms,glutes,hamstrings,lowerBack
    Cable Hammer Curls - Rope Attachment|Cable|biceps|
    Cable Incline Pushdown|Cable|lats|
    Cable Incline Triceps Extension|Cable|triceps|
    Cable Internal Rotation|Cable|shoulders|
    Cable Iron Cross|Cable|chest|
    Cable Judo Flip|Cable|abs|
    Cable Lying Triceps Extension|Cable|triceps|
    Cable One Arm Tricep Extension|Cable|triceps|
    Cable Preacher Curl|Cable|biceps|forearms
    Cable Rear Delt Fly|Cable|shoulders|
    Cable Reverse Crunch|Cable|abs|
    Cable Rope Rear-Delt Rows|Cable|shoulders|biceps,upperBack
    Cable Russian Twists|Cable|abs|
    Cable Seated Crunch|Cable|abs|
    Cable Seated Lateral Raise|Cable|shoulders|upperBack
    Calf Press|Machine|calves|
    Calf Press On The Leg Press Machine|Machine|calves|
    Calf Raises - With Bands|Band|calves|
    Calf Stretch Elbows Against Wall|Mobility|calves|
    Calf Stretch Hands Against Wall|Mobility|calves|
    Calf-Machine Shoulder Shrug|Machine|upperBack|
    Calves Foam Rolling|Mobility|calves|
    Car Deadlift|Other|quads|forearms,glutes,hamstrings,lowerBack,upperBack
    Car Drivers|Barbell|shoulders|forearms
    Carioca Quick Step|Bodyweight|hips|abs,calves,glutes,hamstrings,quads
    Cat Stretch|Mobility|lowerBack|upperBack
    Catch and Overhead Throw|Other|lats|abs,chest,shoulders
    Chain Handle Extension|Other|triceps|
    Chain Press|Other|chest|shoulders,triceps
    Chair Leg Extended Stretch|Mobility|hamstrings|hips
    Chair Lower Back Stretch|Mobility|lats|lowerBack
    Chair Squat|Machine|quads|calves,glutes,hamstrings
    Chair Upper Body Stretch|Mobility|shoulders|biceps,chest
    Chest And Front Of Shoulder Stretch|Mobility|chest|shoulders
    Chest Push (multiple response)|Other|chest|abs,shoulders,triceps
    Chest Push (single response)|Other|chest|abs,shoulders,triceps
    Chest Push from 3 point stance|Other|chest|abs,shoulders,triceps
    Chest Push with Run Release|Other|chest|abs,shoulders,triceps
    Chest Stretch on Stability Ball|Mobility|chest|
    Chin To Chest Stretch|Mobility|upperBack|
    Circus Bell|Other|shoulders|forearms,glutes,hamstrings,lowerBack,upperBack,triceps
    Clean Deadlift|Barbell|hamstrings|forearms,glutes,lowerBack,upperBack,quads
    Clean Shrug|Barbell|upperBack|forearms,shoulders
    Clean and Press|Barbell|shoulders|abs,calves,glutes,hamstrings,lowerBack,upperBack,quads,triceps
    Clean from Blocks|Barbell|quads|calves,glutes,hamstrings,shoulders,upperBack
    Clock Push-Up|Bodyweight|chest|shoulders,triceps
    Close-Grip EZ Bar Curl|Barbell|biceps|forearms
    Close-Grip EZ-Bar Curl with Band|Barbell|biceps|forearms
    Close-Grip EZ-Bar Press|Barbell|triceps|chest,shoulders
    Close-Grip Front Lat Pulldown|Cable|lats|biceps,upperBack,shoulders
    Close-Grip Push-Up off of a Dumbbell|Bodyweight|triceps|abs,chest,shoulders
    Close-Grip Standing Barbell Curl|Barbell|biceps|forearms
    Cocoons|Bodyweight|abs|
    Conan's Wheel|Other|quads|abs,biceps,calves,forearms,lowerBack,shoulders,upperBack
    Cross Over - With Bands|Band|chest|biceps,shoulders
    Cross-Body Crunch|Bodyweight|abs|
    Crucifix|Other|shoulders|forearms
    Crunch - Hands Overhead|Bodyweight|abs|
    Crunch - Legs On Exercise Ball|Other|abs|
    Cuban Press|Dumbbell|shoulders|upperBack
    Deadlift with Bands|Barbell|lowerBack|forearms,glutes,hamstrings,upperBack,quads
    Deadlift with Chains|Barbell|lowerBack|forearms,glutes,hamstrings,upperBack,quads
    Decline Close-Grip Bench To Skull Crusher|Barbell|triceps|chest,shoulders
    Decline Dumbbell Bench Press|Dumbbell|chest|shoulders,triceps
    Decline Dumbbell Flyes|Dumbbell|chest|
    Decline Dumbbell Triceps Extension|Dumbbell|triceps|
    Decline EZ Bar Triceps Extension|Barbell|triceps|
    Decline Oblique Crunch|Bodyweight|abs|
    Decline Reverse Crunch|Bodyweight|abs|
    Depth Jump Leap|Other|quads|hips,calves,glutes,hamstrings
    Dips - Triceps Version|Bodyweight|triceps|chest,shoulders
    Donkey Calf Raises|Other|calves|
    Double Kettlebell Alternating Hang Clean|Kettlebell|hamstrings|biceps,calves,forearms,glutes,lowerBack,quads,upperBack
    Double Kettlebell Jerk|Kettlebell|shoulders|calves,quads,triceps
    Double Kettlebell Push Press|Kettlebell|shoulders|calves,quads,triceps
    Double Kettlebell Snatch|Kettlebell|shoulders|glutes,hamstrings,quads
    Double Kettlebell Windmill|Kettlebell|abs|glutes,hamstrings,shoulders,triceps
    Double Leg Butt Kick|Bodyweight|quads|hips,calves,glutes,hamstrings
    Downward Facing Balance|Other|glutes|abs,hamstrings
    Drop Push|Other|chest|shoulders,triceps
    Dumbbell Alternate Bicep Curl|Dumbbell|biceps|forearms
    Dumbbell Bench Press with Neutral Grip|Dumbbell|chest|shoulders,triceps
    Dumbbell Clean|Dumbbell|hamstrings|calves,forearms,glutes,lowerBack,quads,shoulders,upperBack
    Dumbbell Incline Shoulder Raise|Dumbbell|shoulders|triceps
    Dumbbell Lying One-Arm Rear Lateral Raise|Dumbbell|shoulders|upperBack
    Dumbbell Lying Pronation|Dumbbell|forearms|
    Dumbbell Lying Rear Lateral Raise|Dumbbell|shoulders|
    Dumbbell Lying Supination|Dumbbell|forearms|
    Dumbbell One-Arm Triceps Extension|Dumbbell|triceps|
    Dumbbell One-Arm Upright Row|Dumbbell|shoulders|biceps,upperBack
    Dumbbell Prone Incline Curl|Dumbbell|biceps|
    Dumbbell Raise|Dumbbell|shoulders|biceps
    Dumbbell Scaption|Dumbbell|shoulders|upperBack
    Dumbbell Seated Box Jump|Dumbbell|quads|calves,glutes,hamstrings
    Dumbbell Seated One-Leg Calf Raise|Dumbbell|calves|
    Dumbbell Side Bend|Dumbbell|abs|
    Dumbbell Squat To A Bench|Dumbbell|quads|calves,glutes,hamstrings,lowerBack
    Dumbbell Tricep Extension -Pronated Grip|Dumbbell|triceps|
    Dynamic Back Stretch|Mobility|lats|
    Dynamic Chest Stretch|Mobility|chest|upperBack
    Elbow Circles|Mobility|shoulders|upperBack
    Elbow to Knee|Bodyweight|abs|
    Elbows Back|Mobility|chest|shoulders
    Elevated Back Lunge|Barbell|quads|glutes,hamstrings
    Elevated Cable Rows|Cable|lats|upperBack
    Exercise Ball Crunch|Other|abs|
    Exercise Ball Pull-In|Other|abs|
    Extended Range One-Arm Kettlebell Floor Press|Kettlebell|chest|shoulders,triceps
    External Rotation|Dumbbell|shoulders|
    Fan Bike|Cardio|quads|hamstrings,calves,shoulders,chest
    Fast Skipping|Bodyweight|quads|hips,calves,glutes,hamstrings
    Finger Curls|Barbell|forearms|
    Flat Bench Cable Flyes|Cable|chest|
    Flat Bench Leg Pull-In|Bodyweight|abs|
    Flat Bench Lying Leg Raise|Bodyweight|abs|
    Flexor Incline Dumbbell Curls|Dumbbell|biceps|
    Floor Glute-Ham Raise|Bodyweight|hamstrings|calves,glutes
    Floor Press with Chains|Barbell|triceps|chest,shoulders
    Foot Foam Rolling|Mobility|calves|
    Forward Drag with Press|Other|chest|calves,glutes,hamstrings,quads,shoulders,triceps
    Frankenstein Squat|Barbell|quads|abs,calves,glutes,hamstrings
    Frog Hops|Bodyweight|quads|calves,glutes,hamstrings
    Frog Sit-Ups|Bodyweight|abs|
    Front Barbell Squat To A Bench|Barbell|quads|calves,glutes,hamstrings
    Front Box Jump|Other|hamstrings|hips,calves,glutes,quads
    Front Cone Hops (or hurdle hops)|Other|quads|hips,calves,glutes,hamstrings
    Front Incline Dumbbell Raise|Dumbbell|shoulders|
    Front Leg Raises|Mobility|hamstrings|
    Front Plate Raise|Other|shoulders|
    Front Raise And Pullover|Barbell|chest|lats,shoulders,triceps
    Front Squat (Clean Grip)|Barbell|quads|abs,glutes,hamstrings
    Full Range-Of-Motion Lat Pulldown|Cable|lats|biceps,upperBack,shoulders
    Gironda Sternum Chins|Other|lats|biceps,upperBack
    Glute Kickback|Bodyweight|glutes|hamstrings
    Good Morning off Pins|Barbell|hamstrings|abs,glutes,lowerBack
    Gorilla Chin/Crunch|Bodyweight|abs|biceps,lats
    Groin and Back Stretch|Mobility|hips|
    Groiners|Mobility|hips|
    Hammer Grip Incline DB Bench Press|Dumbbell|chest|shoulders,triceps
    Hamstring Foam Rolling|Mobility|hamstrings|
    Hamstring Stretch|Mobility|hamstrings|
    Hang Clean - Below the Knees|Barbell|quads|calves,forearms,glutes,hamstrings,lowerBack,shoulders,upperBack
    Hang Snatch - Below Knees|Barbell|hamstrings|abs,calves,forearms,glutes,lowerBack,quads,shoulders,upperBack
    Hanging Bar Good Morning|Barbell|hamstrings|abs,glutes,lowerBack
    Hanging Pike|Bodyweight|abs|
    Heaving Snatch Balance|Barbell|quads|abs,forearms,glutes,hamstrings,shoulders,triceps
    Heavy Bag Thrust|Other|chest|abs,shoulders,triceps
    Hip Circles (prone)|Mobility|hips|
    Hip Extension with Bands|Band|glutes|hamstrings
    Hip Flexion with Band|Band|quads|
    Hip Lift with Band|Band|glutes|calves,hamstrings
    Hug A Ball|Mobility|lowerBack|calves,glutes
    Hug Knees To Chest|Mobility|lowerBack|glutes
    Hurdle Hops|Other|hamstrings|hips,calves,glutes
    Hyperextensions With No Hyperextension Bench|Bodyweight|lowerBack|glutes,hamstrings
    IT Band and Glute Stretch|Mobility|hips|
    Iliotibial Tract Foam Rolling|Mobility|hips|
    Incline Barbell Triceps Extension|Barbell|triceps|forearms
    Incline Bench Pull|Barbell|upperBack|lats,shoulders
    Incline Dumbbell Bench With Palms Facing In|Dumbbell|chest|shoulders,triceps
    Incline Dumbbell Flyes|Dumbbell|chest|shoulders
    Incline Dumbbell Flyes - With A Twist|Dumbbell|chest|shoulders
    Incline Hammer Curls|Dumbbell|biceps|
    Incline Inner Biceps Curl|Dumbbell|biceps|
    Incline Push-Up Close-Grip|Bodyweight|triceps|chest,shoulders
    Incline Push-Up Depth Jump|Other|chest|shoulders,triceps
    Incline Push-Up Reverse Grip|Bodyweight|chest|abs,shoulders,triceps
    Incline Push-Up Wide|Bodyweight|chest|abs,shoulders,triceps
    Intermediate Groin Stretch|Mobility|hamstrings|
    Intermediate Hip Flexor and Quad Stretch|Mobility|quads|
    Inverted Row with Straps|Other|upperBack|biceps,lats
    Iron Cross|Dumbbell|shoulders|chest,glutes,hamstrings,lowerBack,quads,upperBack
    Iron Crosses (stretch)|Mobility|quads|
    Isometric Chest Squeezes|Bodyweight|chest|shoulders,triceps
    Isometric Neck Exercise - Front And Back|Bodyweight|upperBack|
    Isometric Neck Exercise - Sides|Bodyweight|upperBack|
    Isometric Wipers|Bodyweight|chest|abs,shoulders,triceps
    Jackknife Sit-Up|Bodyweight|abs|
    Janda Sit-Up|Bodyweight|abs|
    Jefferson Squats|Barbell|quads|calves,glutes,hamstrings,lowerBack,upperBack
    Jerk Balance|Barbell|shoulders|glutes,hamstrings,quads,triceps
    Jerk Dip Squat|Barbell|quads|abs,calves
    Jogging, Treadmill|Cardio|quads|glutes,hamstrings
    Jumping Jacks|Cardio|quads|calves,shoulders
    Keg Load|Other|lowerBack|abs,biceps,calves,forearms,glutes,hamstrings,upperBack,quads,shoulders
    Kettlebell Arnold Press|Kettlebell|shoulders|triceps
    Kettlebell Dead Clean|Kettlebell|hamstrings|calves,glutes,lowerBack,quads,upperBack
    Kettlebell Figure 8|Kettlebell|abs|hamstrings,shoulders
    Kettlebell Halo with Overhead Extension|Kettlebell|shoulders,triceps|upperBack,abs
    Kettlebell Hang Clean|Kettlebell|hamstrings|calves,glutes,lowerBack,shoulders,upperBack
    Kettlebell Overhead Triceps Extension|Kettlebell|triceps|shoulders,abs
    Kettlebell Pass Between The Legs|Kettlebell|abs|glutes,hamstrings,shoulders
    Kettlebell Pirate Ships|Kettlebell|shoulders|abs
    Kettlebell Pistol Squat|Kettlebell|quads|calves,glutes,hamstrings,shoulders
    Kettlebell Seated Press|Kettlebell|shoulders|triceps
    Kettlebell Seesaw Press|Kettlebell|shoulders|triceps
    Kettlebell Sumo High Pull|Kettlebell|upperBack|hips,glutes,hamstrings,quads,shoulders
    Kettlebell Turkish Get-Up (Lunge style)|Kettlebell|shoulders|abs,hamstrings,quads,triceps
    Kickboard Swimming|Cardio|quads|calves,glutes
    Kipping Muscle Up|Other|lats|abs,biceps,forearms,upperBack,shoulders,triceps
    Knee Across The Body|Mobility|glutes|hips,lowerBack
    Knee Circles|Mobility|calves|hamstrings,quads
    Knee Tuck Jump|Bodyweight|hamstrings|hips,calves,glutes,quads
    Knee/Hip Raise On Parallel Bars|Other|abs|
    Kneeling Arm Drill|Bodyweight|shoulders|abs
    Kneeling Cable Crunch With Alternating Oblique Twists|Cable|abs|
    Kneeling Cable Triceps Extension|Cable|triceps|
    Kneeling Forearm Stretch|Mobility|forearms|
    Kneeling High Pulley Row|Cable|lats|biceps,upperBack
    Kneeling Hip Flexor|Mobility|quads|
    Kneeling Jump Squat|Barbell|glutes|calves,hamstrings,quads
    Kneeling Single-Arm High Pulley Row|Cable|lats|biceps,upperBack
    Kneeling Squat|Barbell|glutes|abs,hamstrings,lowerBack
    Landmine 180's|Barbell|abs|glutes,lowerBack,shoulders
    Landmine Linear Jammer|Barbell|shoulders|abs,calves,chest,hamstrings,quads,triceps
    Lateral Cone Hops|Other|hips|calves,glutes,hamstrings,quads
    Lateral Raise - With Bands|Band|shoulders|
    Latissimus Dorsi Foam Rolling|Mobility|lats|
    Leg Lift|Bodyweight|glutes|hamstrings
    Leg Pull-In|Bodyweight|abs|
    Leg-Over Floor Press|Kettlebell|chest|shoulders,triceps
    Leg-Up Hamstring Stretch|Mobility|hamstrings|
    Leverage Deadlift|Machine|quads|glutes,hamstrings
    Leverage Decline Chest Press|Machine|chest|shoulders,triceps
    Leverage High Row|Machine|upperBack|lats
    Leverage Incline Chest Press|Machine|chest|shoulders,triceps
    Leverage Iso Row|Machine|lats|biceps,upperBack
    Leverage Shoulder Press|Machine|shoulders|triceps
    Leverage Shrug|Machine|upperBack|forearms
    Linear 3-Part Start Technique|Bodyweight|hamstrings|calves,quads
    Linear Acceleration Wall Drill|Bodyweight|hamstrings|calves,glutes,quads
    Linear Depth Jump|Other|quads|calves,glutes,hamstrings
    Log Lift|Other|shoulders|abs,chest,glutes,hamstrings,lowerBack,upperBack,quads,triceps
    London Bridges|Other|lats|biceps,forearms,upperBack
    Looking At Ceiling|Mobility|quads|
    Low Cable Crossover|Cable|chest|shoulders
    Low Cable Triceps Extension|Cable|triceps|
    Low Pulley Row To Neck|Cable|shoulders|biceps,upperBack
    Lower Back Curl|Mobility|abs|
    Lower Back Foam Rolling|Mobility|lowerBack|
    Lunge Pass Through|Kettlebell|hamstrings|calves,glutes,quads
    Lunge Sprint|Machine|quads|calves,glutes,hamstrings
    Lying Bent Leg Groin|Mobility|hips|
    Lying Cable Curl|Cable|biceps|
    Lying Cambered Barbell Row|Barbell|upperBack|biceps,lats
    Lying Close-Grip Bar Curl On High Pulley|Cable|biceps|
    Lying Close-Grip Barbell Triceps Extension Behind The Head|Barbell|triceps|
    Lying Close-Grip Barbell Triceps Press To Chin|Barbell|triceps|
    Lying Crossover|Mobility|hips|
    Lying Dumbbell Tricep Extension|Dumbbell|triceps|chest,shoulders
    Lying Face Down Plate Neck Resistance|Other|upperBack|
    Lying Face Up Plate Neck Resistance|Other|upperBack|
    Lying Glute|Mobility|glutes|hips
    Lying Hamstring|Mobility|hamstrings|calves
    Lying High Bench Barbell Curl|Barbell|biceps|
    Lying Machine Squat|Machine|quads|calves,glutes,hamstrings
    Lying One-Arm Lateral Raise|Dumbbell|shoulders|
    Lying Prone Quadriceps|Mobility|quads|
    Lying Rear Delt Raise|Dumbbell|shoulders|
    Lying Supine Dumbbell Curl|Dumbbell|biceps|
    Lying T-Bar Row|Machine|upperBack|biceps,lats
    Lying Triceps Press|Barbell|triceps|
    Machine Bench Press|Machine|chest|shoulders,triceps
    Medicine Ball Full Twist|Other|abs|shoulders
    Medicine Ball Scoop Throw|Other|shoulders|abs,hamstrings,quads
    Middle Back Shrug|Dumbbell|upperBack|
    Middle Back Stretch|Mobility|upperBack|abs,lats,lowerBack
    Mixed Grip Chin|Other|upperBack|biceps,lats
    Moving Claw Series|Bodyweight|hamstrings|calves,quads
    Narrow Stance Hack Squats|Machine|quads|calves,glutes,hamstrings
    Narrow Stance Squats|Barbell|quads|calves,glutes,hamstrings,lowerBack
    Neck Foam Rolling|Mobility|upperBack|
    Neck Press|Barbell|chest|shoulders,triceps
    Oblique Crunches|Bodyweight|abs|
    Oblique Crunches - On The Floor|Bodyweight|abs|
    Olympic Squat|Barbell|quads|calves,glutes,hamstrings
    On Your Side Quad Stretch|Mobility|quads|
    On-Your-Back Quad Stretch|Mobility|quads|
    One Arm Against Wall|Mobility|lats|
    One Arm Chin-Up|Other|upperBack|biceps,forearms,lats
    One Arm Floor Press|Barbell|triceps|chest,shoulders
    One Arm Pronated Dumbbell Triceps Extension|Dumbbell|triceps|
    One Arm Supinated Dumbbell Triceps Extension|Dumbbell|triceps|
    One Half Locust|Mobility|quads|abs,biceps,chest
    One Handed Hang|Mobility|lats|biceps
    One Knee To Chest|Mobility|glutes|hamstrings,lowerBack
    One Leg Barbell Squat|Barbell|quads|calves,glutes,hamstrings
    One-Arm Flat Bench Dumbbell Flye|Dumbbell|chest|
    One-Arm High-Pulley Cable Side Bends|Cable|abs|
    One-Arm Incline Lateral Raise|Dumbbell|shoulders|
    One-Arm Kettlebell Clean|Kettlebell|hamstrings|glutes,lowerBack,shoulders,upperBack
    One-Arm Kettlebell Clean and Jerk|Kettlebell|shoulders|
    One-Arm Kettlebell Floor Press|Kettlebell|chest|triceps
    One-Arm Kettlebell Jerk|Kettlebell|shoulders|calves,quads,triceps
    One-Arm Kettlebell Military Press To The Side|Kettlebell|shoulders|triceps
    One-Arm Kettlebell Para Press|Kettlebell|shoulders|triceps
    One-Arm Kettlebell Push Press|Kettlebell|shoulders|calves,quads,triceps
    One-Arm Kettlebell Row|Kettlebell|upperBack|biceps,lats
    One-Arm Kettlebell Snatch|Kettlebell|shoulders|calves,glutes,hamstrings,lowerBack,upperBack,triceps
    One-Arm Kettlebell Split Jerk|Kettlebell|shoulders|glutes,hamstrings,quads,triceps
    One-Arm Kettlebell Split Snatch|Kettlebell|shoulders|hamstrings,quads
    One-Arm Long Bar Row|Barbell|upperBack|biceps,lats
    One-Arm Medicine Ball Slam|Other|abs|lats,shoulders
    One-Arm Open Palm Kettlebell Clean|Kettlebell|hamstrings|forearms,glutes,lowerBack,quads,shoulders
    One-Arm Overhead Kettlebell Squats|Kettlebell|quads|calves,glutes,hamstrings,shoulders
    One-Arm Side Deadlift|Barbell|quads|abs,calves,glutes,hamstrings,lowerBack,upperBack
    One-Arm Side Laterals|Dumbbell|shoulders|
    One-Legged Cable Kickback|Cable|glutes|hamstrings
    Open Palm Kettlebell Clean|Kettlebell|hamstrings|glutes,lowerBack,quads,shoulders
    Otis-Up|Other|abs|chest,shoulders,triceps
    Overhead Cable Curl|Cable|biceps|
    Overhead Lat|Mobility|lats|triceps
    Overhead Stretch|Mobility|abs|chest,forearms,lats,triceps
    Overhead Triceps|Mobility|triceps|lats
    Pallof Press With Rotation|Cable|abs|chest,shoulders,triceps
    Palms-Down Dumbbell Wrist Curl Over A Bench|Dumbbell|forearms|
    Palms-Down Wrist Curl Over A Bench|Barbell|forearms|
    Palms-Up Barbell Wrist Curl Over A Bench|Barbell|forearms|
    Palms-Up Dumbbell Wrist Curl Over A Bench|Dumbbell|forearms|
    Parallel Bar Dip|Other|triceps|chest,shoulders
    Pelvic Tilt Into Bridge|Mobility|lowerBack|
    Peroneals Foam Rolling|Mobility|calves|
    Peroneals Stretch|Mobility|calves|
    Physioball Hip Bridge|Other|glutes|hamstrings
    Pin Presses|Barbell|triceps|chest,forearms,lats,upperBack,shoulders
    Piriformis Foam Rolling|Mobility|glutes|
    Plate Pinch|Other|forearms|
    Plate Twist|Other|abs|
    Platform Hamstring Slides|Other|hamstrings|glutes
    Plie Dumbbell Squat|Dumbbell|quads|abs,calves,glutes,hamstrings
    Plyo Kettlebell Pushups|Kettlebell|chest|shoulders,triceps
    Posterior Tibialis Stretch|Mobility|calves|
    Power Clean from Blocks|Barbell|hamstrings|quads
    Power Jerk|Barbell|quads|abs,calves,glutes,hamstrings,shoulders,triceps
    Power Partials|Dumbbell|shoulders|
    Power Snatch from Blocks|Barbell|quads|calves,forearms,glutes,hamstrings,lowerBack,shoulders,upperBack,triceps
    Power Stairs|Other|hamstrings|hips,calves,glutes,lowerBack,quads,shoulders,upperBack
    Preacher Hammer Dumbbell Curl|Dumbbell|biceps|forearms
    Press Sit-Up|Barbell|abs|chest,shoulders,triceps
    Prone Manual Hamstring|Bodyweight|hamstrings|
    Push Press - Behind the Neck|Barbell|shoulders|calves,quads,triceps
    Push Up to Side Plank|Bodyweight|chest|abs,shoulders,triceps
    Push-Up Wide|Bodyweight|chest|abs,shoulders,triceps
    Push-Ups - Close Triceps Position|Bodyweight|triceps|chest,shoulders
    Push-Ups With Feet Elevated|Bodyweight|chest|shoulders,triceps
    Push-Ups With Feet On An Exercise Ball|Other|chest|shoulders,triceps
    Pushups (Close and Wide Hand Positions)|Bodyweight|chest|shoulders,triceps
    Pyramid|Mobility|lowerBack|shoulders
    Quad Stretch|Mobility|quads|
    Quadriceps Foam Rolling|Mobility|quads|
    Quick Leap|Other|quads|calves,hamstrings
    Rack Delivery|Barbell|shoulders|forearms,upperBack
    Rack Pull with Bands|Barbell|lowerBack|forearms,glutes,hamstrings,quads,upperBack
    Rear Leg Raises|Mobility|quads|
    Recumbent Bike|Cardio|quads|calves,glutes,hamstrings
    Return Push from Stance|Other|shoulders|chest,triceps
    Reverse Band Bench Press|Barbell|triceps|chest,forearms,lats,upperBack,shoulders
    Reverse Band Box Squat|Barbell|quads|hips,calves,forearms,glutes,hamstrings,lowerBack
    Reverse Band Deadlift|Barbell|lowerBack|hips,calves,glutes,hamstrings,quads
    Reverse Band Power Squat|Barbell|quads|hips,calves,glutes,hamstrings,lowerBack
    Reverse Band Sumo Deadlift|Barbell|hamstrings|hips,calves,forearms,glutes,lowerBack,quads,upperBack
    Reverse Barbell Preacher Curls|Barbell|biceps|forearms
    Reverse Flyes|Dumbbell|shoulders|
    Reverse Flyes With External Rotation|Dumbbell|shoulders|
    Reverse Grip Bent-Over Rows|Barbell|upperBack|biceps,lats,shoulders
    Reverse Grip Triceps Pushdown|Cable|triceps|
    Reverse Lunge with Torso Rotation|Mobility|lowerBack|abs,hips,glutes,hamstrings,quads
    Reverse Plate Curls|Other|biceps|forearms
    Reverse Triceps Bench Press|Barbell|triceps|chest,shoulders
    Rhomboids Foam Rolling|Mobility|upperBack|
    Rickshaw Carry|Other|forearms|abs,calves,glutes,hamstrings,lowerBack,quads,upperBack
    Rickshaw Deadlift|Other|quads|forearms,glutes,hamstrings,lowerBack,upperBack
    Rocket Jump|Bodyweight|quads|calves,hamstrings
    Rocking Standing Calf Raise|Barbell|calves|
    Rocky Pull-Ups/Pulldowns|Other|lats|biceps,upperBack,shoulders
    Romanian Deadlift from Deficit|Barbell|hamstrings|forearms,glutes,lowerBack,upperBack
    Rope Crunch|Cable|abs|
    Rope Straight-Arm Pulldown|Cable|lats|
    Round The World Shoulder Stretch|Mobility|shoulders|biceps,chest
    Rowing, On Water|Cardio|lats|shoulders,biceps,abs
    Runner's Stretch|Mobility|hamstrings|calves
    Running, Outdoor|Cardio|quads|hamstrings,calves,glutes
    Running, Treadmill|Cardio|quads|calves,glutes,hamstrings
    Sandbag Load|Other|quads|abs,biceps,calves,forearms,glutes,hamstrings,lowerBack,upperBack,shoulders
    Scissors Jump|Bodyweight|quads|glutes,hamstrings
    Seated Band Hamstring Curl|Other|hamstrings|
    Seated Barbell Military Press|Barbell|shoulders|triceps
    Seated Barbell Twist|Barbell|abs|
    Seated Bent-Over One-Arm Dumbbell Triceps Extension|Dumbbell|triceps|
    Seated Bent-Over Two-Arm Dumbbell Triceps Extension|Dumbbell|triceps|
    Seated Biceps|Mobility|biceps|chest,shoulders
    Seated Cable Shoulder Press|Cable|shoulders|triceps
    Seated Calf Stretch|Mobility|calves|hamstrings,lowerBack
    Seated Close-Grip Concentration Barbell Curl|Barbell|biceps|
    Seated Dumbbell Inner Biceps Curl|Dumbbell|biceps|
    Seated Dumbbell Palms-Down Wrist Curl|Dumbbell|forearms|
    Seated Dumbbell Palms-Up Wrist Curl|Dumbbell|forearms|
    Seated Flat Bench Leg Pull-In|Bodyweight|abs|
    Seated Floor Hamstring Stretch|Mobility|hamstrings|calves
    Seated Front Deltoid|Mobility|shoulders|chest
    Seated Glute|Mobility|glutes|hips
    Seated Hamstring|Mobility|hamstrings|calves
    Seated Hamstring and Calf Stretch|Mobility|hamstrings|calves
    Seated Head Harness Neck Resistance|Other|upperBack|
    Seated Leg Tucks|Bodyweight|abs|
    Seated One-Arm Dumbbell Palms-Down Wrist Curl|Dumbbell|forearms|
    Seated One-Arm Dumbbell Palms-Up Wrist Curl|Dumbbell|forearms|
    Seated One-arm Cable Pulley Rows|Cable|upperBack|biceps,lats
    Seated Overhead Stretch|Mobility|abs|
    Seated Palm-Up Barbell Wrist Curl|Barbell|forearms|
    Seated Palms-Down Barbell Wrist Curl|Barbell|forearms|
    Seated Side Lateral Raise|Dumbbell|shoulders|
    Seated Triceps Press|Dumbbell|triceps|
    Seated Two-Arm Palms-Up Low-Pulley Wrist Curl|Cable|forearms|
    See-Saw Press (Alternating Side Press)|Dumbbell|shoulders|abs,triceps
    Shotgun Row|Cable|lats|biceps,upperBack
    Shoulder Circles|Mobility|shoulders|upperBack
    Shoulder Press - With Bands|Band|shoulders|triceps
    Shoulder Raise|Mobility|shoulders|lats
    Shoulder Stretch|Mobility|shoulders|
    Side Hop-Sprint|Other|quads|hips,calves,hamstrings
    Side Jackknife|Bodyweight|abs|
    Side Laterals to Front Raise|Dumbbell|shoulders|upperBack
    Side Leg Raises|Mobility|hips|
    Side Lying Groin Stretch|Mobility|hips|hamstrings
    Side Standing Long Jump|Bodyweight|quads|calves,glutes,hamstrings
    Side To Side Chins|Other|lats|biceps,forearms,upperBack,shoulders
    Side Wrist Pull|Mobility|shoulders|forearms,lats
    Side to Side Box Shuffle|Other|quads|hips,calves,hamstrings
    Side-Lying Floor Stretch|Mobility|lats|
    Single Dumbbell Raise|Dumbbell|shoulders|forearms,upperBack
    Single Leg Butt Kick|Bodyweight|quads|calves,hamstrings
    Single Leg Push-off|Other|quads|calves,hamstrings
    Single-Arm Cable Crossover|Cable|chest|
    Single-Cone Sprint Drill|Other|quads|calves,glutes,hamstrings
    Single-Leg High Box Squat|Other|quads|glutes,hamstrings
    Single-Leg Hop Progression|Other|quads|hips,calves,hamstrings
    Single-Leg Lateral Hop|Other|quads|hips,calves,hamstrings
    Single-Leg Stride Jump|Other|quads|hips,calves,hamstrings
    Sit Squats|Mobility|quads|hips,glutes,hamstrings
    Skating|Cardio|quads|hips,calves,glutes,hamstrings
    Sled Drag - Harness|Other|quads|calves,glutes,hamstrings
    Sled Overhead Backward Walk|Other|shoulders|calves,upperBack,quads
    Sled Overhead Triceps Extension|Other|triceps|
    Sled Reverse Flye|Other|shoulders|
    Sledgehammer Swings|Other|abs|calves,forearms,lats,upperBack,shoulders
    Smith Incline Shoulder Raise|Barbell|shoulders|chest
    Smith Machine Behind the Back Shrug|Machine|upperBack|shoulders
    Smith Machine Bent Over Row|Machine|upperBack|biceps,lats,shoulders
    Smith Machine Close-Grip Bench Press|Machine|triceps|chest,shoulders
    Smith Machine Hang Power Clean|Machine|hamstrings|glutes,lowerBack,quads,shoulders,upperBack
    Smith Machine Hip Raise|Machine|abs|
    Smith Machine Incline Bench Press|Machine|chest|shoulders,triceps
    Smith Machine Leg Press|Machine|quads|calves,glutes,hamstrings
    Smith Machine One-Arm Upright Row|Machine|shoulders|biceps,upperBack
    Smith Machine Overhead Shoulder Press|Machine|shoulders|triceps
    Smith Machine Pistol Squat|Machine|quads|calves,glutes,hamstrings
    Smith Machine Reverse Calf Raises|Machine|calves|
    Smith Machine Stiff-Legged Deadlift|Machine|hamstrings|glutes,lowerBack
    Smith Single-Leg Split Squat|Machine|quads|calves,glutes,hamstrings
    Snatch Shrug|Barbell|upperBack|forearms,shoulders
    Snatch from Blocks|Barbell|quads|calves,forearms,glutes,hamstrings,lowerBack,shoulders,upperBack,triceps
    Speed Band Overhead Triceps|Band|triceps|
    Speed Box Squat|Barbell|quads|calves,glutes,hamstrings
    Speed Squats|Barbell|quads|calves,glutes,hamstrings,lowerBack
    Spell Caster|Dumbbell|abs|glutes,shoulders
    Spider Crawl|Bodyweight|abs|chest,shoulders,triceps
    Spinal Stretch|Mobility|upperBack|lats,lowerBack
    Split Clean|Barbell|quads|calves,forearms,glutes,hamstrings,lowerBack,shoulders,upperBack
    Split Snatch|Barbell|hamstrings|calves,forearms,glutes,lowerBack,quads,shoulders,upperBack,triceps
    Squat Jerk|Barbell|quads|calves,glutes,hamstrings,shoulders,triceps
    Squat with Bands|Barbell|quads|hips,calves,glutes,hamstrings,lowerBack
    Squat with Chains|Barbell|quads|hips,calves,glutes,hamstrings,lowerBack
    Squat with Plate Movers|Barbell|quads|hips,calves,glutes,hamstrings
    Stairmaster|Cardio|quads|calves,glutes,hamstrings
    Standing Alternating Dumbbell Press|Dumbbell|shoulders|triceps
    Standing Barbell Calf Raise|Barbell|calves|
    Standing Barbell Press Behind Neck|Barbell|shoulders|triceps
    Standing Bent-Over One-Arm Dumbbell Triceps Extension|Dumbbell|triceps|shoulders
    Standing Bent-Over Two-Arm Dumbbell Triceps Extension|Dumbbell|triceps|
    Standing Biceps Cable Curl|Cable|biceps|
    Standing Biceps Stretch|Mobility|biceps|chest,shoulders
    Standing Bradford Press|Barbell|shoulders|triceps
    Standing Cable Chest Press|Cable|chest|shoulders,triceps
    Standing Cable Lift|Cable|abs|shoulders
    Standing Cable Wood Chop|Cable|abs|shoulders
    Standing Concentration Curl|Dumbbell|biceps|forearms
    Standing Dumbbell Calf Raise|Dumbbell|calves|
    Standing Dumbbell Press|Dumbbell|shoulders|triceps
    Standing Dumbbell Reverse Curl|Dumbbell|biceps|forearms
    Standing Dumbbell Straight-Arm Front Delt Raise Above Head|Dumbbell|shoulders|
    Standing Dumbbell Triceps Extension|Dumbbell|triceps|
    Standing Dumbbell Upright Row|Dumbbell|upperBack|biceps,shoulders
    Standing Elevated Quad Stretch|Mobility|quads|
    Standing Front Barbell Raise Over Head|Barbell|shoulders|
    Standing Gastrocnemius Calf Stretch|Mobility|calves|hamstrings
    Standing Hamstring and Calf Stretch|Mobility|hamstrings|
    Standing Hip Circles|Mobility|hips|
    Standing Hip Flexors|Mobility|quads|
    Standing Inner-Biceps Curl|Dumbbell|biceps|
    Standing Lateral Stretch|Mobility|abs|
    Standing Long Jump|Bodyweight|quads|calves,glutes,hamstrings
    Standing Low-Pulley Deltoid Raise|Cable|shoulders|forearms
    Standing Low-Pulley One-Arm Triceps Extension|Cable|triceps|chest,shoulders
    Standing Olympic Plate Hand Squeeze|Other|forearms|biceps
    Standing One-Arm Cable Curl|Cable|biceps|
    Standing One-Arm Dumbbell Curl Over Incline Bench|Dumbbell|biceps|
    Standing One-Arm Dumbbell Triceps Extension|Dumbbell|triceps|chest,shoulders
    Standing Overhead Barbell Triceps Extension|Barbell|triceps|shoulders
    Standing Palm-In One-Arm Dumbbell Press|Dumbbell|shoulders|triceps
    Standing Palms-In Dumbbell Press|Dumbbell|shoulders|triceps
    Standing Palms-Up Barbell Behind The Back Wrist Curl|Barbell|forearms|
    Standing Pelvic Tilt|Mobility|lowerBack|glutes
    Standing Rope Crunch|Cable|abs|
    Standing Soleus And Achilles Stretch|Mobility|calves|
    Standing Toe Touches|Mobility|hamstrings|calves
    Standing Towel Triceps Extension|Bodyweight|triceps|
    Standing Two-Arm Overhead Throw|Other|shoulders|chest,lats
    Step Mill|Cardio|quads|calves,glutes,hamstrings
    Step-up with Knee Raise|Bodyweight|glutes|hamstrings,quads
    Stiff Leg Barbell Good Morning|Barbell|lowerBack|glutes,hamstrings
    Stiff-Legged Dumbbell Deadlift|Dumbbell|hamstrings|glutes,lowerBack
    Stomach Vacuum|Mobility|abs|
    Straight Bar Bench Mid Rows|Barbell|upperBack|biceps,lats
    Straight Raises on Incline Bench|Barbell|shoulders|upperBack
    Stride Jump Crossover|Other|quads|hips,calves,hamstrings
    Sumo Deadlift with Bands|Barbell|hamstrings|hips,forearms,glutes,lowerBack,upperBack,quads
    Sumo Deadlift with Chains|Barbell|hamstrings|hips,forearms,glutes,lowerBack,upperBack,quads
    Supine Chest Throw|Other|triceps|chest,shoulders
    Supine One-Arm Overhead Throw|Other|abs|chest,lats,shoulders
    Supine Two-Arm Overhead Throw|Other|abs|chest,lats,shoulders
    Suspended Fallout|Other|abs|chest,lowerBack,shoulders
    Suspended Push-Up|Other|chest|shoulders,triceps
    Suspended Reverse Crunch|Other|abs|
    Suspended Row|Other|upperBack|biceps,lats
    Suspended Split Squat|Other|quads|hips,calves,glutes,hamstrings
    Swimming, Backstroke|Cardio|lats|shoulders,triceps,calves
    Swimming, Breaststroke|Cardio|chest|shoulders,quads,calves
    Swimming, Butterfly|Cardio|lats|chest,shoulders,abs
    Swimming, Freestyle|Cardio|lats|shoulders,triceps,calves
    T-Bar Row with Handle|Barbell|upperBack|biceps,lats
    The Straddle|Mobility|hamstrings|hips,calves
    Toe Touchers|Mobility|abs|
    Torso Rotation|Mobility|abs|
    Trail Running/Walking|Cardio|quads|calves,glutes,hamstrings
    Tricep Side Stretch|Mobility|triceps|shoulders
    Triceps Pushdown - V-Bar Attachment|Cable|triceps|
    Triceps Stretch|Mobility|triceps|lats
    Tuck Crunch|Bodyweight|abs|
    Two-Arm Dumbbell Preacher Curl|Dumbbell|biceps|
    Two-Arm Kettlebell Clean|Kettlebell|shoulders|calves,glutes,hamstrings,lowerBack,upperBack
    Two-Arm Kettlebell Jerk|Kettlebell|shoulders|calves,quads,triceps
    Two-Arm Kettlebell Military Press|Kettlebell|shoulders|triceps
    Two-Arm Kettlebell Row|Kettlebell|upperBack|biceps,lats
    Underhand Cable Pulldowns|Cable|lats|biceps,upperBack,shoulders
    Upper Back Stretch|Mobility|upperBack|
    Upper Back-Leg Grab|Mobility|hamstrings|lowerBack,upperBack
    Upright Row - With Bands|Band|upperBack|shoulders
    Upward Stretch|Mobility|shoulders|chest,lats
    V-Bar Pulldown|Cable|lats|biceps,upperBack,shoulders
    V-Bar Pullup|Bodyweight|lats|biceps,upperBack,shoulders
    Vertical Swing|Dumbbell|hamstrings|glutes,quads,shoulders
    Walking, Outdoor|Cardio|quads|calves,hamstrings,glutes
    Walking, Treadmill|Cardio|quads|calves,glutes,hamstrings
    Weighted Ball Hyperextension|Other|lowerBack|glutes,hamstrings,upperBack
    Weighted Ball Side Bend|Other|abs|
    Weighted Bench Dip|Other|triceps|chest,shoulders
    Weighted Crunches|Other|abs|
    Weighted Jump Squat|Barbell|quads|calves,glutes,hamstrings,lowerBack
    Weighted Sissy Squat|Barbell|quads|calves,glutes,hamstrings
    Weighted Sit-Ups - With Bands|Other|abs|
    Weighted Squat|Other|quads|calves,glutes,hamstrings
    Wide Stance Barbell Squat|Barbell|quads|calves,glutes,hamstrings,lowerBack
    Wide Stance Stiff Legs|Barbell|hamstrings|hips,glutes,lowerBack
    Wide-Grip Barbell Bench Press|Barbell|chest|shoulders,triceps
    Wide-Grip Decline Barbell Bench Press|Barbell|chest|shoulders,triceps
    Wide-Grip Decline Barbell Pullover|Barbell|chest|shoulders,triceps
    Wide-Grip Pulldown Behind The Neck|Cable|lats|biceps,upperBack,shoulders
    Wide-Grip Rear Pull-Up|Bodyweight|lats|biceps,upperBack,shoulders
    Wide-Grip Standing Barbell Curl|Barbell|biceps|
    Windmills|Mobility|hips|glutes,hamstrings,lowerBack
    Wrist Circles|Mobility|forearms|
    Wrist Rotations with Straight Bar|Barbell|forearms|
    Zottman Preacher Curl|Dumbbell|biceps|forearms
    """
}

/// How to do each exercise, step by step, by exercise id.
actor ExerciseSteps {
    static let shared = ExerciseSteps()
    private var all: [String: [String]]?

    func steps(for id: String) -> [String] {
        if all == nil {
            let data = Bundle.main.url(forResource: "ExerciseSteps", withExtension: "json").flatMap { try? Data(contentsOf: $0) }
            all = data.flatMap { try? JSONDecoder().decode([String: [String]].self, from: $0) } ?? [:]
        }
        return all?[id] ?? []
    }
}
