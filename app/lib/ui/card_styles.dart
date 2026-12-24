// Styles people pick for their profile card (Settings > Profile): a background behind the card and, for some, a frame
// around it that glows or slowly turns. Saved by name on the server; a style this app doesn't know shows as Plain.
//
// Every style in the app is in [allCardStyles]: the ones that are out ([cardStyles]) and every batch that isn't out yet
// ([upcomingCardBatches]). The owner decides in the app (Settings → Admin → Cards, server/card-catalog.mjs) which are
// hidden, free, paid, seasonal or not for sale, and what's in which bundle; no build is needed for that.
// A new batch of styles: put them in `card_upcoming_<batch>.dart` (starting `part of 'card_styles.dart';`) as
// `const upcoming<Batch>CardStyles = <CardStyle>[...]`, add a `part` line for it below and one line to
// [upcomingCardBatches] (`'<batch>': upcoming<Batch>CardStyles,`). The batch stays hidden from everyone but the
// owners and admins (the server holds everyone else to it) until the owner makes its styles available. Ids are for
// good: never reuse or rename one (cards are saved by them).
import 'dart:async';
import 'dart:math';
import 'dart:typed_data' show Float32List, Int32List, Uint16List;
import 'dart:ui'
    show
        ClipOp,
        Image,
        ImageFilter,
        ImageShader,
        PathMetric,
        Picture,
        PictureRecorder,
        PointMode,
        RSTransform,
        VertexMode,
        Vertices,
        instantiateImageCodecFromBuffer;

import 'package:flutter/foundation.dart' show debugPrint, defaultTargetPlatform, kIsWeb, visibleForTesting;
import 'package:flutter/rendering.dart' show BoxConstraints, PaintingContext, PipelineOwner, RenderBox, RenderProxyBox;
import 'package:flutter/services.dart' show rootBundle;
import 'package:material_ui/material_ui.dart' hide Image;

import '../card_access.dart';
import '../graphics_cache.dart' show LargeBlur;
import 'gpt1_ink.dart';
import 'profile_banner.dart' show ProfileBanner;
import 'theme.dart';
import 'window_active.dart';

part 'card_layers.dart';
part 'card_motifs.dart';
part 'card_upcoming_com.dart';
part 'card_upcoming_com_ranks.dart';
part 'com_banners.dart';
part 'com_banners_cards.dart';
part 'com_banners_christmas.dart';
part 'com_banners_new.dart';
part 'com_banners_paint.dart';
part 'com_banners_painted.dart';
part 'com_banners_pictures.dart';
part 'com_banners_comic.dart';
part 'com_banners_dream.dart';
part 'com_banners_dusk.dart';
part 'com_banners_first.dart';
part 'com_banners_ink.dart';
part 'com_banners_legend.dart';
part 'com_banners_more.dart';
part 'com_banners_pixel.dart';
part 'com_banners_plans.dart';
part 'com_banners_print.dart';
part 'com_banners_props.dart';
part 'com_banners_scenery.dart';
part 'com_banners_styles.dart';
part 'com_banners_wild.dart';
part 'card_anime.dart';
part 'card_upcoming_gpt1.dart';
part 'card_upcoming_gpt2.dart';
part 'card_upcoming_claude1.dart';
part 'card_upcoming_claude2.dart';
part 'card_upcoming_claude1_dark.dart';
part 'card_upcoming_claude1_anime.dart';
part 'card_upcoming_claude1_cute.dart';
part 'card_upcoming_claude1_gamer.dart';
part 'card_upcoming_claude1_play.dart';
part 'card_upcoming_claude1_quest.dart';

/// Stable names are also used in saved mixes.
enum CardTint {
  red('Red', 0xFFFF3030),
  orange('Orange', 0xFFFF8037),
  gold('Gold', 0xFFFFC94A),
  lime('Lime', 0xFFC6F54C),
  green('Green', 0xFF5CF0A0),
  mint('Mint', 0xFF28E2C2),
  cyan('Cyan', 0xFF36E4FF),
  blue('Blue', 0xFF5AA8FF),
  purple('Purple', 0xFFB57BFF),
  pink('Pink', 0xFFFF6FC8),
  rose('Rose', 0xFFFF417C),
  white('Pearl', 0xFFEDE8DE);

  const CardTint(this.label, this.rgb);
  final String label;
  final int rgb;
  Color get color => Color(rgb);
  Color get flame => switch (this) {
    purple => const Color(0xFFA54CFF),
    blue => const Color(0xFF3D8CFF),
    _ => color,
  };
}

enum CardDecor {
  none,
  snow,
  lights,
  lightning,
  smoke,
  inksmoke,
  voidorb,
  blaze,
  dragon,
  glow,
  sadrain,
  darkflame,
  aura,
  seal,
  wings,
  vortex,
  crescent,
  shards,
  fox,
  lotusbloom,
  eclipse,
  speedlines,
  feathers,
  wisps,
  redglare,
  fire,
  water,
  dice,
  slots,
  cards,
  roulette,
  bullets,
  meteors,
  fireflies,
  blossoms,
  bubbles,
  borealis,
  peaks,
  synth,
  stars,
  koi,
  jellies,
  butterflies,
  leaves,
  lanterns,
  hearts,
  confetti,
  fireworks,
  skyline,
  equalizer,
  planets,
  ripples,
  pixels,

  // Excluded from both the picker and saved mixes, even for hand-written ids.
  gpt1ThornOath.private('Thorn oath'),
  gpt1RedRoost.private('Red roost'),
  gpt1LastMass.private('Last mass'),
  gpt1SoulTax.private('Soul tax'),
  gpt1BlackGuard.private('Black guard'),
  gpt1FlashBoil.private('Flash boil'),
  gpt1HexTide.private('Hex tide'),
  gpt1SplitSky.private('Split sky'),
  gpt1DrawCut.private('Draw cut'),
  gpt1LimitBreak.private('Limit break'),
  gpt1PeachMail.private('Peach mail'),
  gpt1LilacSpell.private('Lilac spell'),
  gpt1PetalPark.private('Petal park'),
  gpt1MilkBun.private('Milk bun'),
  gpt1MoonRibbon.private('Moon ribbon'),
  gpt1NightOps.private('Night ops'),
  gpt1CoreLock.private('Core lock'),
  gpt1GhostUnit.private('Ghost unit'),
  gpt1DropPoint.private('Drop point'),
  gpt1Overclock.private('Overclock'),
  gpt1ColdBrass.private('Cold brass'),
  gpt1LongSight.private('Long sight'),
  gpt1RailShot.private('Rail shot'),
  gpt1WildFinish.private('Wild finish'),
  gpt1HotBore.private('Hot bore'),
  gpt1VelvetPot.private('Velvet pot'),
  gpt1AceHigh.private('Ace high'),
  gpt1LuckyPair.private('Lucky pair'),
  gpt1GoldRush.private('Gold rush'),
  gpt1NightStrip.private('Night strip'),
  gpt1InsertCoin.private('Insert coin'),
  gpt1RedLine.private('Red line'),
  gpt1DeepOrbit.private('Deep orbit'),
  gpt1RainMarket.private('Rain market'),
  gpt1FinalCup.private('Final cup'),
  gpt1RuneFlask.private('Rune flask'),
  gpt1Mimic.private('Mimic'),
  gpt1DuskGate.private('Dusk gate'),
  gpt1BlackSail.private('Black sail'),
  gpt1AshBird.private('Ash bird'),
  gpt1GraveShift.private('Grave shift'),
  gpt1StormGod.private('Storm god'),
  gpt1SerpentPeak.private('Serpent peak'),
  gpt1NightMix.private('Night mix'),
  gpt1OnAir.private('On air'),
  gpt1PineRain.private('Pine rain'),
  gpt1BlueHourBay.private('Blue hour bay'),
  gpt1CafePaws.private('Cafe paws'),
  gpt1StillPond.private('Still pond'),
  gpt1FineTime.private('Fine time'),

  gpt2Bloodwood.private('Bloodwood'),
  gpt2WidowGlass.private('Widow glass'),
  gpt2PaleRider.private('Pale rider'),
  gpt2BlackOrchard.private('Black orchard'),
  gpt2GrimTide.private('Grim tide'),
  gpt2BlueRupture.private('Blue rupture'),
  gpt2SunEater.private('Sun eater'),
  gpt2Crosswind.private('Crosswind'),
  gpt2RoseStrike.private('Rose strike'),
  gpt2IceVein.private('Ice vein'),
  gpt2CraneLake.private('Crane lake'),
  gpt2PaperFestival.private('Paper festival'),
  gpt2BambooRain.private('Bamboo rain'),
  gpt2FoxShrine.private('Fox shrine'),
  gpt2FallingSilk.private('Falling silk'),
  gpt2SunTemple.private('Sun temple'),
  gpt2WorldTree.private('World tree'),
  gpt2SkyForge.private('Sky forge'),
  gpt2Hydra.private('Hydra'),
  gpt2Firebird.private('Firebird'),
  gpt2CloudCandy.private('Cloud candy'),
  gpt2ButterflyBall.private('Butterfly ball'),
  gpt2StarKeeper.private('Star keeper'),
  gpt2PearlPalace.private('Pearl palace'),
  gpt2TeaParty.private('Tea party'),
  gpt2WhaleSong.private('Whale song'),
  gpt2CoralGlow.private('Coral glow'),
  gpt2LastLight.private('Last light'),
  gpt2KoiPond.private('Koi pond'),
  gpt2SeaMonster.private('Sea monster'),
  gpt2GravityWell.private('Gravity well'),
  gpt2DustLanding.private('Dust landing'),
  gpt2IceGiant.private('Ice giant'),
  gpt2StarChart.private('Star chart'),
  gpt2MoonBase.private('Moon base'),
  gpt2Afterburn.private('Afterburn'),
  gpt2SkyRail.private('Sky rail'),
  gpt2ArcadeRush.private('Arcade rush'),
  gpt2Amplifier.private('Amplifier'),
  gpt2Lockdown.private('Lockdown'),
  gpt2FireflyHollow.private('Firefly hollow'),
  gpt2NorthernPass.private('Northern pass'),
  gpt2GoldenFall.private('Golden fall'),
  gpt2Glasshouse.private('Glasshouse'),
  gpt2NightCamp.private('Night camp'),
  gpt2Thunderhead.private('Thunderhead'),
  gpt2Magma.private('Magma'),
  gpt2TidalForce.private('Tidal force'),
  gpt2PrismBreak.private('Prism break'),
  gpt2Sandstorm.private('Sandstorm'),

  // Batch claude-1, private in the same way (drawn in card_upcoming_claude1.dart and its group files).
  bloodmoon.private('Blood moon'),
  cursedblade.private('Cursed blade'),
  ravencourt.private('Raven court'),
  necromancer.private('Necromancer'),
  demonsigil.private('Demon sigil'),
  darkknight.private('Dark knight'),
  cursedaura.private('Cursed aura'),
  crimsonslash.private('Crimson slash'),
  thunderbreak.private('Thunder break'),
  impactframe.private('Impact frame'),
  firewave.private('Fire wave'),
  voidshatter.private('Void shatter'),
  spiritburst.private('Spirit burst'),
  windcutter.private('Wind cutter'),
  magicalgirl.private('Magical girl'),
  sakurabreeze.private('Sakura breeze'),
  cottonsky.private('Cotton candy sky'),
  crystalwings.private('Crystal butterflies'),
  sweetheart.private('Sweetheart'),
  moonbunny.private('Moon bunny'),
  kitty.private('Kitty'),
  carbon.private('Carbon'),
  tactical.private('Tactical'),
  mechcore.private('Mech core'),
  neondagger.private('Neon dagger'),
  tracers.private('Tracer fire'),
  marksman.private('Marksman'),
  camo.private('Night camo'),
  engraved.private('Engraved gold'),
  highroller.private('High roller'),
  vegas.private('Vegas nights'),
  goldvault.private('Gold vault'),
  houseofcards.private('House of cards'),
  pixelquest.private('Pixel quest'),
  turbo.private('Turbo'),
  comet.private('Comet'),
  outbreak.private('Outbreak'),
  champion.private('Champion'),
  dropzone.private('Drop zone'),
  loot.private('Legendary loot'),
  ronin.private('Ronin'),
  corsair.private('Corsair'),
  neoncity.private('Neon city'),
  mistforest.private('Misty forest'),
  deepocean.private('Deep ocean'),
  clubnight.private('Club night'),
  lofi.private('Lo-fi night'),
  phoenix.private('Phoenix'),
  rgbroom.private('RGB room'),
  obsidian.private('Obsidian'),
  nat20.private('Natural 20'),
  dungeon.private('Dungeon crawl'),
  spellbook.private('Spellbook'),
  hoard.private('Dragon hoard'),
  comTide.private('Moonwake'),
  comAscent.private('Crimson Steps'),
  comNeon.private('Neon Ronin'),
  comFrost.private('Whiteout'),
  comEclipse.private('Golden Eclipse'),
  comDune.private('Long Caravan'),
  comTemple.private('Lost Temple'),
  comStorm.private('Stormwatch'),
  comOrbit.private('Orbital Drop'),
  comGlass.private('Glass Cathedral'),
  comStriker.private('Crossed Steel'),
  comVanguard.private('Shield Wall'),
  comAce.private('Winged Ace'),
  comElite.private('Amethyst Crown'),
  comLegend.private('Golden Oath'),

  // Batch claude-2: the COM banners' scenes (card_upcoming_claude2.dart). Listed last.
  sceneClutch.private('Clutch or kick'),
  sceneSigil.private('Night sigil'),
  sceneStarfall.private('Starfall'),
  scenePanels.private('Last page'),
  sceneGreatWave.private('Great wave'),
  sceneJadeDragon.private('Jade dragon'),
  sceneInsertCoin.private('Arcade night'),
  sceneLastTrain.private('Last train'),
  sceneSitePlan.private('Site plan'),
  sceneJellyDrift.private('Jelly drift'),
  sceneOneTap.private('One tap'),
  sceneNoMercy.private('No mercy'),
  sceneAceUp.private('Ace up the sleeve'),
  sceneLastRound.private('Last round'),
  sceneBoom.private('Boom'),
  sceneHardCarry.private('Hard carry'),
  sceneGlitch.private('Glitch'),
  sceneZeroFear.private('Zero fear'),
  sceneFastHands.private('Fast hands'),
  sceneMvp.private('Mvp'),
  sceneStreetKing.private('Street king'),
  sceneStickerBomb.private('Sticker bomb'),
  sceneRival.private('Rivals'),
  sceneRooftop.private('Lunch on the roof'),
  sceneAfterSchool.private('After school'),
  sceneFinalBoss.private('Final boss'),
  sceneRamenBreak.private('Ramen break'),
  sceneSpeedRun.private('Speedrun'),
  sceneCatPaws.private('Cat paws'),
  sceneColdStare.private('Cold stare'),
  sceneInkCrane.private('Crane dance'),
  sceneInkBamboo.private('Quiet bamboo'),
  sceneInkCarp.private('Two carp'),
  sceneInkRaven.private('Raven moon'),
  sceneCloudPeaks.private('Cloud peaks'),
  sceneWhiteSerpent.private('White serpent'),
  sceneLoneWolf.private('Lone wolf'),
  sceneBoneGarden.private('Bone garden'),
  sceneWanderer.private('Wanderer'),
  sceneInkOctopus.private('Ink octopus'),
  sceneRedFan.private('Red fan'),
  sceneThousandCranes.private('Thousand cranes'),
  sceneSnowBridge.private('Snow bridge'),
  sceneKoiLeap.private('Dragon gate'),
  sceneFoxWedding.private('Fox wedding'),
  sceneThunderDrum.private('Thunder drums'),
  sceneMapleBoat.private('Maple river'),
  sceneIrisMarsh.private('Iris marsh'),
  sceneOwlMoon.private('Owl moon'),
  sceneTigerGrass.private('Tiger grass'),
  sceneMoonSwing.private('Moon swing'),
  sceneGlassHeart.private('Glass heart'),
  scenePearlTide.private('Pearl tide'),
  sceneCloudCastle.private('Cloud castle'),
  sceneSkyTram.private('Sky tram'),
  sceneWishJar.private('Jar of wishes'),
  sceneAuroraFox.private('Aurora fox'),
  sceneAngelWing.private('Angel wings'),
  sceneSoapBubbles.private('Soap bubbles'),
  sceneSnowGlobe.private('Snow globe'),
  sceneMoonRabbit.private('Moon rabbit'),
  scenePaperSea.private('Paper sea'),
  scenePixelDungeon.private('Dungeon run'),
  scenePixelRacer.private('Night racer'),
  scenePixelOcean.private('Deep dive'),
  scenePixelCafe.private('Late café'),
  scenePixelSpace.private('Space patrol'),
  scenePixelFarm.private('Harvest day'),
  scenePixelDragon.private('Dragon keep'),
  scenePixelSnow.private('Snowed in'),
  scenePixelCity.private('City rain'),
  scenePixelCastle.private('Old castle'),
  sceneGasStation.private('Last gas'),
  sceneFerrisWheel.private('Fairground'),
  sceneDriveIn.private('Drive-in'),
  sceneHarborLights.private('Harbour lights'),
  sceneDesertRoad.private('Desert rider'),
  scenePhoneBooth.private('Last call'),
  sceneRooftopCats.private('Rooftop cats'),
  sceneNightMarket.private('Night market'),
  sceneNightDiner.private('Night diner'),
  sceneWindmillField.private('Windmills'),
  sceneCampVan.private('Weekend van'),
  sceneCanalLanterns.private('Canal lanterns'),
  sceneFieldStrip.private('Field strip'),
  sceneSubPlan.private('Submarine plans'),
  sceneStarMap.private('Star map'),
  sceneRadarSweep.private('Radar'),
  sceneThermal.private('Thermal'),
  sceneDroneView.private('Drone view'),
  sceneCircuitHeart.private('Circuit heart'),
  sceneSafeCracker.private('Safecracker'),
  sceneSkyWhale.private('Sky whale'),
  sceneMantaNight.private('Manta night'),
  sceneCoralCity.private('Coral city'),
  sceneKraken.private('Kraken'),
  sceneTurtleIsle.private('Turtle island'),
  sceneMushroomGrove.private('Mushroom grove'),
  sceneFireflyRiver.private('Firefly river'),
  sceneHiddenFalls.private('Hidden falls'),
  sceneBonsai.private('Bonsai'),
  sceneHummingbird.private('Hummingbird'),
  sceneSleepingGiant.private('Sleeping giant'),
  sceneFloatingIsles.private('Floating isles'),
  sceneGryphon.private('Gryphon'),
  scenePotionShelf.private('Potion shelf'),
  sceneSwordStone.private('Sword in the stone'),
  sceneCheckmate.private('Checkmate'),
  sceneIceThrone.private('Ice throne'),
  sceneSunGate.private('Sun gate'),
  sceneGrandFinal.private('Grand final'),
  sceneTrophyRoom.private('Trophy room'),
  sceneBreach.private('Breach'),
  sceneTenSeconds.private('Ten seconds'),
  sceneNightVision.private('Night vision'),
  scenePaperPlanes.private('Paper planes'),
  sceneLanternSteps.private('Lantern steps'),
  sceneFirstSnow.private('First snow'),
  sceneFloatingLights.private('Floating lanterns'),
  sceneAmberValley.private('Amber valley'),
  sceneBlossomRoad.private('Blossom road'),
  sceneWarmCabin.private('Warm cabin'),
  sceneStormLight.private('Storm light'),
  sceneSummerField.private('Summer field'),
  sceneRedCanyon.private('Red canyon'),
  sceneMossTemple.private('Moss temple'),
  sceneAshMountain.private('Ash mountain'),
  sceneRopeBridge.private('Rope bridge'),
  sceneLavenderHour.private('Lavender hour'),
  sceneLamplitCove.private('Lamplit cove'),
  sceneHotSpring.private('Hot spring'),
  sceneAboveClouds.private('Above the clouds'),
  sceneStarryCamp.private('Starry camp'),
  sceneRiceTerraces.private('Rice terraces'),
  sceneAuroraLake.private('Aurora lake'),
  sceneShipwreckBay.private('Shipwreck bay'),
  sceneChristmasVillage.private('Christmas village'),
  sceneSantaFlight.private('Santa’s flight'),
  sceneChristmasHearth.private('Christmas fireside'),
  sceneChristmasFir.private('Great fir'),
  sceneChristmasCabin.private('Christmas cabin');

  const CardDecor() : _privateLabel = null;
  const CardDecor.private(this._privateLabel);
  final String? _privateLabel;
  bool get isPrivate => _privateLabel != null;

  /// The gpt-2 and claude-1 painters account for the actual position of the profile banner.
  bool get _usesBanner => isPrivate && !name.startsWith('gpt1');

  /// A full scene that fills the top of the card (the private batches, gpt1- and claude1-): over a banner it plays
  /// once when the card opens and then fades away, so it doesn't hide the person's banner.
  bool get scene => name.startsWith('gpt1') || name.startsWith('claude1') || coversBanner;

  /// The COM cards (not Comet, which only starts with the same letters).
  bool get isCom => index >= comTide.index && !isScene;

  /// Batch claude-2's, each a scene of the COM banners.
  bool get isScene => index >= sceneClutch.index;

  /// Its scene takes the banner's place for good, or stays below a picture the person wants to keep in view.
  bool get coversBanner => isCom || isScene;
  static final selectable = values.where((d) => !d.isPrivate).toList(growable: false);

  /// Also draws a layer over the card (its words, the picture): a few things passing in front, for depth. The rest of
  /// it is drawn behind the words like any [behind] effect. Only batch claude-1's private effects have one.
  bool get front => _claude1Effects[this]?.front != null;

  /// Played once each time the card opens (a roll, a spin, a deal), and how long it takes.
  Duration? get opening => switch (this) {
    dice => const Duration(milliseconds: 1500),
    slots => const Duration(milliseconds: 2400),
    cards => const Duration(milliseconds: 1800),
    roulette => const Duration(milliseconds: 3200),
    _ => null,
  };

  /// Drawn behind the card's text instead of over it (flames and waves fill the bottom, where the card has text).
  bool get behind => isPrivate || const {
    smoke, inksmoke, sadrain, fire, water, voidorb, blaze, dragon, glow, darkflame,
    aura, seal, wings, vortex, crescent, shards, fox, lotusbloom, eclipse, speedlines, feathers, wisps,
    koi, jellies, butterflies, leaves, lanterns, hearts, confetti, fireworks, skyline, equalizer, planets, ripples,
    redglare, meteors, fireflies, blossoms, bubbles, borealis, peaks, synth, stars,
  }.contains(this);

  CardTint? get defaultTint => switch (this) {
    glow => CardTint.purple,
    darkflame => CardTint.white,
    dragon => CardTint.blue,
    aura => CardTint.blue,
    seal => CardTint.gold,
    wings => CardTint.purple,
    vortex => CardTint.cyan,
    crescent => CardTint.pink,
    shards => CardTint.blue,
    fox => CardTint.red,
    lotusbloom => CardTint.pink,
    eclipse => CardTint.orange,
    speedlines => CardTint.green,
    feathers => CardTint.white,
    wisps => CardTint.mint,
    _ => null,
  };

  // Keep the original names for every colour that older apps can display.
  String savedName(CardTint? choice) {
    final tint = choice ?? defaultTint;
    if (tint == null || defaultTint == null) return name;
    return switch (this) {
      glow => 'glow${tint.name}',
      darkflame => tint == CardTint.white ? name : 'darkflame${tint.name}',
      dragon when tint == CardTint.blue => 'waterdragon',
      dragon when tint == CardTint.orange => 'firedragon',
      dragon when tint == CardTint.purple => 'thunderdragon',
      _ => tint == defaultTint ? name : '$name-${tint.name}',
    };
  }

  static final _saved = {
    for (final effect in selectable)
      if (effect.defaultTint == null)
        effect.name: (effect, null)
      else
        for (final tone in CardTint.values) effect.savedName(tone): (effect, tone),
  };

  /// The effect whose styles also unlock this one (a hand-drawn take on an effect comes with that effect).
  CardDecor get unlockedBy => this == inksmoke ? smoke : this;

  /// Its name in the Customise menu.
  String get label => switch (this) {
    none => 'None',
    meteors => 'Meteors',
    fireflies => 'Fireflies',
    blossoms => 'Blossoms',
    bubbles => 'Bubbles',
    borealis => 'Polar lights',
    peaks => 'Moonrise',
    synth => 'Retro grid',
    stars => 'Star map',
    koi => 'Koi pond',
    jellies => 'Jellyfish',
    butterflies => 'Butterflies',
    leaves => 'Autumn leaves',
    lanterns => 'Sky lanterns',
    hearts => 'Hearts',
    confetti => 'Confetti',
    fireworks => 'Fireworks',
    skyline => 'City lights',
    equalizer => 'Equalizer',
    planets => 'Solar system',
    ripples => 'Raindrops',

    snow => 'Snow',
    lights => 'Fairy lights',
    lightning => 'Lightning',
    smoke => 'Smoke',
    inksmoke => 'Hand-drawn smoke',
    voidorb => 'Purple orb',
    blaze => 'Blazing fire',
    dragon => 'Dragon',
    glow => 'Glow',
    sadrain => 'Sad rain',
    darkflame => 'Dark flames',
    aura => 'Spirit aura',
    seal => 'Arcane seal',
    wings => 'Astral wings',
    vortex => 'Vortex',
    crescent => 'Crescent rush',
    shards => 'Crystal storm',
    fox => 'Spirit mask',
    lotusbloom => 'Lotus bloom',
    eclipse => 'Solar eclipse',
    speedlines => 'Flash step',
    feathers => 'Feathers',
    wisps => 'Soul lights',
    redglare => 'Red glare',
    fire => 'Flames',
    water => 'Waves',
    dice => 'Rolling die',
    slots => 'Slot machine',
    cards => 'Royal flush',
    roulette => 'Roulette',
    bullets => 'Shootout',
    pixels => 'Pixels',
    _ => _privateLabel!,
  };
}

/// How a frame is drawn: a plain line in its colours (going round when it turns), or one drawn like an effect.
enum FrameKind {
  /// A line in the frame's colours, glowing or not.
  line,

  /// Pixel art: blocks stepping round the corners with lights running round (the Pixel frame).
  pixel,

  /// A soft glow that breathes, with out-of-focus lights going round and petals drifting off it, like the Glow
  /// effects (its first colour; its last is the light).
  glow,

  /// Tattered black flames licking in from the edge against a haze of its first colour, like the Dark flames.
  darkflame,

  /// A violet edge with sparks streaking round it and pulses running along it, like the Purple orb.
  voidedge,

  /// Hard-edged anime flames in colour bands (its colours, outside in), like Blazing fire and the fire dragon.
  blaze,

  /// Electric arcs jumping along the edge, like the lightning dragon.
  crackle,

  /// Waves running round the edge with foam and bubbles, like the water dragon.
  tide,

  deco,
  circuit,
  stitch,
  orbit,
  ink,
  diamonds,
  pearls,
  chain,
  rosettes,
  beats,
  chevron,
  piano,
  braid,
  ivy,
  lotus,
  frostleaf,
  sunburst,
}

class CardStyle {
  const CardStyle(this.id, this.name, {this.colors, this.frame, this.turning = false, this.glow = false, this.edge = FrameKind.line, this.fromBanner = false, this.decor = CardDecor.none, this.tint});
  final String id;
  final String name;

  /// The background, top to bottom; null: the app's own panel colour.
  final List<Color>? colors;

  /// A frame round the card in these colours (going round it); null: none.
  final List<Color>? frame;

  /// The frame's colours slowly go round.
  final bool turning;

  /// The frame glows.
  final bool glow;

  /// How the frame is drawn. The Pixel frame: blocks stepping round the corners, [frame]'s first colour with lights in
  /// its last running round it and its second inside.
  final FrameKind edge;

  /// The background is made from the person's banner colour.
  final bool fromBanner;

  /// Drawn over the card.
  final CardDecor decor;
  final CardTint? tint;

  /// Your own gradient (see [customCardStyle]).
  bool get custom => id == 'custom' || id.startsWith('custom-');

  /// Which sample in the picker this is: 'custom' for any of your own gradients.
  String get kind => custom ? 'custom' : id;

  /// Whether anything on the card moves.
  bool get moving => (turning && frame != null) || decor != CardDecor.none;

  bool get plain => colors == null && !fromBanner && frame == null && decor == CardDecor.none;

  /// The background for someone whose banner is [banner]; null for the app's panel colour. A dark banner colour is
  /// shaded darker so the words on it stay readable; a white one stays white (the card gets dark words, see [light]).
  List<Color>? background(Color banner) => fromBanner
      ? (isLightCardColor(banner)
          ? [banner, Color.lerp(banner, Colors.black, .06)!]
          : [Color.lerp(banner, Colors.black, .45)!, Color.lerp(banner, Colors.black, .82)!])
      : colors;

  /// A white card: its words and icons are dark (see [CardTone]).
  bool light(Color banner) => background(banner)?.every(isLightCardColor) ?? false;

  /// The colour behind the profile picture's ring, where the banner ends.
  Color top(Color banner) => background(banner)?.first ?? panelColor;

  /// The colour of the boxes on the card (about me, member since...): a light grey on a white card.
  Color box(Color banner) => background(banner) == null
      ? railColor
      : Colors.black.withValues(alpha: light(banner) ? .07 : .3);
}

/// White or nearly (light enough that white words on it can't be read): such a card colour isn't shaded darker, and
/// the card gets dark words instead. Pastels (the Yellow accent and lighter) stay below this, so they're shaded as before.
bool isLightCardColor(Color c) => c.computeLuminance() >= .8;

/// The colours of the words on a card: dark on a white card ([StyledCard] gives it to what's on it), else the app's own.
class CardTone extends InheritedWidget {
  const CardTone({super.key, required this.light, required super.child});
  final bool light;

  static bool of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<CardTone>()?.light ?? false;

  /// The words' colour.
  static Color ink(BuildContext context) => of(context) ? lightInk : Colors.white;

  /// Quieter words (labels, hints): [mutedText] on a dark card.
  static Color muted(BuildContext context) => of(context) ? lightMuted : mutedText;

  /// The accent, darkened on a white card so it can be read there.
  static Color accentOf(BuildContext context) => of(context) ? Color.lerp(accent, Colors.black, .5)! : accent;

  static const lightInk = Color(0xFF15171C);
  static const lightMuted = Color(0xFF555B66);

  /// [base] with dark words and icons, for what's on a white card.
  static ThemeData lightTheme(ThemeData base) => base.copyWith(
    textTheme: base.textTheme.apply(bodyColor: lightInk, displayColor: lightInk),
    primaryTextTheme: base.primaryTextTheme.apply(bodyColor: lightInk, displayColor: lightInk),
    iconTheme: base.iconTheme.copyWith(color: lightInk),
    hintColor: lightMuted,
    colorScheme: base.colorScheme.copyWith(onSurface: lightInk, onSurfaceVariant: lightMuted),
    listTileTheme: base.listTileTheme.copyWith(textColor: lightInk, iconColor: lightInk),
    textSelectionTheme: base.textSelectionTheme.copyWith(cursorColor: lightInk),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(foregroundColor: lightInk, side: const BorderSide(color: Colors.black26))
          .merge(base.outlinedButtonTheme.style),
    ),
  );

  @override
  bool updateShouldNotify(CardTone old) => old.light != light;
}

const _rainbow = [
  Color(0xFFFF5F6D),
  Color(0xFFFFC371),
  Color(0xFF7CFFB2),
  Color(0xFF5BC0FF),
  Color(0xFFB57BFF),
  Color(0xFFFF5F6D),
];

/// The ready-made styles. A card is saved by one's id, or as a mix of their parts (see [CardParts]), so none may be
/// taken out or given another id. Their names are from when a style was picked whole; the Customise menu lists each
/// background and frame under a name of its own ([CardParts.colourGroups], [CardParts.frameGroups]).
const cardStyles = [
  CardStyle('plain', 'Plain'),
  CardStyle('banner', 'Banner colour', fromBanner: true),
  CardStyle('midnight', 'Midnight', colors: [Color(0xFF27355C), Color(0xFF161C36), Color(0xFF080B19)]),
  CardStyle('sunset', 'Sunset', colors: [Color(0xFFA04E43), Color(0xFF772D55), Color(0xFF30153D)]),
  CardStyle('ocean', 'Ocean', colors: [Color(0xFF16637A), Color(0xFF0B405B), Color(0xFF081B34)]),
  CardStyle('forest', 'Forest', colors: [Color(0xFF206042), Color(0xFF123E31), Color(0xFF091F1C)]),
  // Your own gradient; this one is only its sample before you pick colours.
  CardStyle('custom', 'Custom gradient', colors: [Color(0xFF5A2F78), Color(0xFF1A0E26)]),
  CardStyle('sakura', 'Sakura', colors: [Color(0xFF6E3550), Color(0xFF26141F)], frame: [Color(0xFFFF9FC7), Color(0xFFFFE3EF), Color(0xFFFF9FC7)]),
  CardStyle(
    'gold',
    'Gold',
    colors: [Color(0xFF634122), Color(0xFF392517), Color(0xFF1D140E)],
    frame: [Color(0xFFFFE39A), Color(0xFFB8860B), Color(0xFFFFF4CF), Color(0xFFB8860B), Color(0xFFFFE39A)],
    turning: true,
  ),
  CardStyle(
    'neon',
    'Neon',
    colors: [Color(0xFF12051F), Color(0xFF05020A)],
    frame: [Color(0xFF4EEAFF), Color(0xFF8975FF), Color(0xFFFF69D2), Color(0xFF8975FF), Color(0xFF4EEAFF)],
    turning: true,
    glow: true,
  ),
  CardStyle('holo', 'Holo', colors: [Color(0xFF1C1A2E), Color(0xFF0C0B14)], frame: _rainbow, turning: true, glow: true),
  CardStyle(
    'ember',
    'Ember',
    colors: [Color(0xFF812D21), Color(0xFF4A161B), Color(0xFF210B12)],
    frame: [Color(0xFFFF4500), Color(0xFFFFB347), Color(0xFFFF4500)],
    turning: true,
    glow: true,
  ),
  CardStyle(
    'christmas',
    'Christmas',
    colors: [Color(0xFF8E1B24), Color(0xFF2A0709)],
    frame: [Color(0xFFFFD36B), Color(0xFFB8860B), Color(0xFFFFF1C4), Color(0xFFB8860B), Color(0xFFFFD36B)],
    turning: true,
    decor: CardDecor.lights,
  ),
  CardStyle(
    'evergreen',
    'Evergreen',
    colors: [Color(0xFF1F5A34), Color(0xFF07160C)],
    frame: [Color(0xFFE53935), Color(0xFFFFD36B), Color(0xFFE53935)],
    turning: true,
    glow: true,
    decor: CardDecor.snow,
  ),
  CardStyle(
    'candy-cane',
    'Candy cane',
    colors: [Color(0xFF3A1016), Color(0xFF12060A)],
    frame: [..._candy, ..._candy, ..._candy, ..._candy, ..._candy, ..._candy, Color(0xFFE8263A)],
    turning: true,
  ),
  CardStyle(
    'gingerbread',
    'Gingerbread',
    colors: [Color(0xFF6B3E1E), Color(0xFF26140A)],
    frame: [Color(0xFFFFFFFF), Color(0xFFF3E6D8), Color(0xFFFFFFFF)],
    decor: CardDecor.lights,
  ),
  CardStyle('snowfall', 'Snowfall', colors: [Color(0xFF233A63), Color(0xFF0A1122)], decor: CardDecor.snow),
  CardStyle(
    'frost',
    'Frost',
    colors: [Color(0xFF3F6E8C), Color(0xFF101E2B)],
    frame: [Color(0xFFBFEFFF), Color(0xFFFFFFFF), Color(0xFF7FCBEA), Color(0xFFFFFFFF), Color(0xFFBFEFFF)],
    turning: true,
    glow: true,
    decor: CardDecor.snow,
  ),
  CardStyle(
    'aurora',
    'Aurora',
    colors: [Color(0xFF11615A), Color(0xFF10363F), Color(0xFF11152A)],
    frame: [Color(0xFF3DFFB0), Color(0xFF2FC4FF), Color(0xFFA66BFF), Color(0xFF2FC4FF), Color(0xFF3DFFB0)],
    turning: true,
    glow: true,
  ),
  CardStyle(
    'storm',
    'Storm',
    colors: [Color(0xFF2A3050), Color(0xFF0A0C16)],
    frame: [Color(0xFFB9C8FF), Color(0xFF5F6CFF), Color(0xFFFFFFFF), Color(0xFF5F6CFF), Color(0xFFB9C8FF)],
    turning: true,
    glow: true,
    decor: CardDecor.lightning,
  ),
  CardStyle('smoke', 'Smoke', colors: [Color(0xFF495162), Color(0xFF2A303D), Color(0xFF131721)], decor: CardDecor.smoke),
  CardStyle(
    'inferno',
    'Inferno',
    colors: [Color(0xFF4A1606), Color(0xFF140402)],
    frame: [Color(0xFFFF2A00), Color(0xFFFFB000), Color(0xFFFF2A00)],
    turning: true,
    glow: true,
    decor: CardDecor.fire,
  ),
  CardStyle('waves', 'Waves', colors: [Color(0xFF125C7C), Color(0xFF061628)], decor: CardDecor.water),
  CardStyle(
    'dice',
    'Lucky dice',
    colors: [Color(0xFF1E5A34), Color(0xFF0A1E12)],
    frame: [Color(0xFFFFFFFF), Color(0xFFE8E8E8), Color(0xFFFFFFFF)],
    decor: CardDecor.dice,
  ),
  CardStyle(
    'jackpot',
    'Jackpot',
    colors: [Color(0xFF5A0E1A), Color(0xFF16040A)],
    frame: [Color(0xFFFFE39A), Color(0xFFB8860B), Color(0xFFFFF4CF), Color(0xFFB8860B), Color(0xFFFFE39A)],
    turning: true,
    glow: true,
    decor: CardDecor.slots,
  ),
  CardStyle(
    'royal-flush',
    'Royal flush',
    colors: [Color(0xFF0F5A32), Color(0xFF04200F)],
    frame: [Color(0xFFFFE39A), Color(0xFFB8860B), Color(0xFFFFE39A)],
    decor: CardDecor.cards,
  ),
  CardStyle(
    'roulette',
    'Roulette',
    colors: [Color(0xFF2E0B12), Color(0xFF09070A)],
    frame: [..._roulette, ..._roulette, ..._roulette, ..._roulette, ..._roulette, ..._roulette, Color(0xFFC8202F)],
    turning: true,
    decor: CardDecor.roulette,
  ),
  CardStyle('shootout', 'Shootout', colors: [Color(0xFF4A3420), Color(0xFF150D06)], decor: CardDecor.bullets),
  CardStyle(
    'pixel',
    'Pixel',
    colors: [Color(0xFF49338C), Color(0xFF282060), Color(0xFF0D0A26)],
    frame: [Color(0xFFFF4FA3), Color(0xFF8A5CFF), Color(0xFFFFE066)],
    turning: true,
    edge: FrameKind.pixel,
    decor: CardDecor.pixels,
  ),
  CardStyle('eclipse', 'Eclipse', colors: [Color(0xFF59295F), Color(0xFF25183E), Color(0xFF08091D)]),
  CardStyle('ultraviolet', 'Ultraviolet', colors: [Color(0xFF4A36A3), Color(0xFF372164), Color(0xFF140A2C)]),
  CardStyle('nebula', 'Nebula', colors: [Color(0xFF225B84), Color(0xFF492B75), Color(0xFF200E3B)]),
  CardStyle('blue-hour', 'Blue hour', colors: [Color(0xFF365E9E), Color(0xFF1B3568), Color(0xFF10172E)]),
  CardStyle('night-train', 'Night train', colors: [Color(0xFF3D465D), Color(0xFF202940), Color(0xFF090F20)]),
  CardStyle('oil-slick', 'Oil slick', colors: [Color(0xFF384875), Color(0xFF174952), Color(0xFF2F193C)]),
  CardStyle('apricot', 'Apricot', colors: [Color(0xFF994D33), Color(0xFF733239), Color(0xFF321831)]),
  CardStyle('mulberry', 'Mulberry', colors: [Color(0xFF892F62), Color(0xFF561845), Color(0xFF240D2C)]),
  CardStyle('terracotta', 'Terracotta', colors: [Color(0xFF954735), Color(0xFF612B20), Color(0xFF281313)]),
  CardStyle('marigold', 'Marigold', colors: [Color(0xFF87551C), Color(0xFF593211), Color(0xFF25170D)]),
  CardStyle('rosewood', 'Rosewood', colors: [Color(0xFF804451), Color(0xFF562337), Color(0xFF26111C)]),
  CardStyle('peach-dusk', 'Peach dusk', colors: [Color(0xFF924F59), Color(0xFF593360), Color(0xFF241838)]),
  CardStyle('lagoon', 'Lagoon', colors: [Color(0xFF006768), Color(0xFF054256), Color(0xFF081C30)]),
  CardStyle('juniper', 'Juniper', colors: [Color(0xFF386350), Color(0xFF16433C), Color(0xFF0C2323)]),
  CardStyle('moss', 'Moss', colors: [Color(0xFF546532), Color(0xFF313F22), Color(0xFF121F16)]),
  CardStyle('glacier', 'Glacier', colors: [Color(0xFF31668C), Color(0xFF20506A), Color(0xFF142D43)]),
  CardStyle('dunes', 'Dunes', colors: [Color(0xFF775537), Color(0xFF533A2F), Color(0xFF2D1E19)]),
  CardStyle('deep-sea', 'Deep sea', colors: [Color(0xFF154170), Color(0xFF0E274E), Color(0xFF021222)]),
  CardStyle('pearl', 'Pearl', colors: [Color(0xFFFFFDF7), Color(0xFFF8F6F2), Color(0xFFEDECF6)]),
  CardStyle('porcelain', 'Porcelain', colors: [Color(0xFFF9FCFF), Color(0xFFEDF7FF), Color(0xFFE3EFFF)]),
  CardStyle('mint-milk', 'Mint milk', colors: [Color(0xFFFAFFFA), Color(0xFFE8FBF2), Color(0xFFDEF5EE)]),
  CardStyle('blush', 'Blush', colors: [Color(0xFFFFF9F9), Color(0xFFFFF1F4), Color(0xFFFFE8EF)]),
  CardStyle('lilac-mist', 'Lilac mist', colors: [Color(0xFFFCF9FF), Color(0xFFF7F1FF), Color(0xFFEFEAFF)]),
  CardStyle('lemon-ice', 'Lemon ice', colors: [Color(0xFFFFFDF7), Color(0xFFFFF9DF), Color(0xFFFFF1D7)]),
  CardStyle('copper', 'Copper', frame: [Color(0xFF9A5139), Color(0xFFFFCA94), Color(0xFFFFF0D3), Color(0xFFFFCA94), Color(0xFF9A5139)], turning: true),
  CardStyle('moonstone', 'Moonstone', frame: [Color(0xFF7899AA), Color(0xFFDAFCFF), Color(0xFFF4F2FF), Color(0xFFDAFCFF), Color(0xFF7899AA)], turning: true),
  CardStyle('opal', 'Opal', frame: [Color(0xFF79E5D6), Color(0xFFF6CCFF), Color(0xFFFFF9C2), Color(0xFFF6CCFF), Color(0xFF79E5D6)], turning: true),
  CardStyle('orchid', 'Orchid', frame: [Color(0xFF854CDE), Color(0xFFF885CF), Color(0xFFFFE1FA), Color(0xFFF885CF), Color(0xFF854CDE)], turning: true),
  CardStyle('sea-glass', 'Sea glass', frame: [Color(0xFF1B9699), Color(0xFF76ECCA), Color(0xFFDFFFFA), Color(0xFF76ECCA), Color(0xFF1B9699)], turning: true),
  CardStyle('solar', 'Solar', frame: [Color(0xFFE95753), Color(0xFFFF9849), Color(0xFFFFF2A3), Color(0xFFFF9849), Color(0xFFE95753)], turning: true),
  CardStyle('black-pearl', 'Black pearl', frame: [Color(0xFF252839), Color(0xFF596581), Color(0xFFB4C4D8), Color(0xFF596581), Color(0xFF252839)], turning: true),
  CardStyle('amethyst', 'Amethyst', frame: [Color(0xFF5C3BA7), Color(0xFFB695FF), Color(0xFFF2DDFF), Color(0xFFB695FF), Color(0xFF5C3BA7)], turning: true),
  CardStyle('deco', 'Deco', frame: [Color(0xFFE9BA6B), Color(0xFFFFF1BD)], turning: true, edge: FrameKind.deco),
  CardStyle('circuit', 'Circuit', frame: [Color(0xFF32DCC0), Color(0xFFD0FFF9)], turning: true, edge: FrameKind.circuit),
  CardStyle('stitch', 'Stitch', frame: [Color(0xFFF3A2BB), Color(0xFFFFF2E7)], turning: true, edge: FrameKind.stitch),
  CardStyle('orbit', 'Orbit', frame: [Color(0xFF9694FF), Color(0xFFE0E9FF)], turning: true, edge: FrameKind.orbit),
  CardStyle('diamonds', 'Diamonds', frame: [Color(0xFF76C7FF), Color(0xFFEBFCFF)], turning: true, edge: FrameKind.diamonds),
  CardStyle('pearls', 'Pearl strand', frame: [Color(0xFFC8ACF4), Color(0xFFFFFAFC)], turning: true, edge: FrameKind.pearls),
  CardStyle('chain', 'Chain', frame: [Color(0xFFC48442), Color(0xFFFFF3B5)], turning: true, edge: FrameKind.chain),
  CardStyle('rosettes', 'Rosettes', frame: [Color(0xFFFF75AD), Color(0xFFFFDB82)], turning: true, edge: FrameKind.rosettes),
  CardStyle('beats', 'Sound bars', frame: [Color(0xFF20CCAF), Color(0xFFBFFF84)], turning: true, edge: FrameKind.beats),
  CardStyle('chevron', 'Fast lane', frame: [Color(0xFFFF623B), Color(0xFFFFDB79)], turning: true, edge: FrameKind.chevron),
  CardStyle('piano', 'Piano keys', frame: [Color(0xFF5B6793), Color(0xFFF4F4FF)], turning: true, edge: FrameKind.piano),
  CardStyle('braid', 'Braided', frame: [Color(0xFF9082FF), Color(0xFFFF97CC)], turning: true, edge: FrameKind.braid),
  CardStyle('ivy', 'Ivy', frame: [Color(0xFF40BD88), Color(0xFFB4F588)], turning: true, edge: FrameKind.ivy),
  CardStyle('lotus', 'Lotus', frame: [Color(0xFFDA79FB), Color(0xFFFEE2FA)], turning: true, edge: FrameKind.lotus),
  CardStyle('frostleaf', 'Fern', frame: [Color(0xFF51B8D5), Color(0xFFA5FFEE)], turning: true, edge: FrameKind.frostleaf),
  CardStyle('sunburst', 'Sun rays', frame: [Color(0xFFFF8C36), Color(0xFFFFF69F)], turning: true, edge: FrameKind.sunburst),
  // Frames that go with the newer effects (glows, dark flames, the orb, blazing fire, the dragons, hand-drawn smoke).
  // Only picked as a frame in the Customise menu; they have no background of their own.
  CardStyle('glowedge-purple', 'Purple glow frame', frame: [Color(0xFFB57BFF), Color(0xFFF0E2FF)], turning: true, edge: FrameKind.glow),
  CardStyle('glowedge-blue', 'Blue glow frame', frame: [Color(0xFF5AA8FF), Color(0xFFDDEEFF)], turning: true, edge: FrameKind.glow),
  CardStyle('glowedge-pink', 'Pink glow frame', frame: [Color(0xFFFF6FC8), Color(0xFFFFE0F3)], turning: true, edge: FrameKind.glow),
  CardStyle('glowedge-gold', 'Gold glow frame', frame: [Color(0xFFFFC94A), Color(0xFFFFF3D2)], turning: true, edge: FrameKind.glow),
  CardStyle('glowedge-green', 'Green glow frame', frame: [Color(0xFF5CF0A0), Color(0xFFDDFFEC)], turning: true, edge: FrameKind.glow),
  CardStyle('darkedge', 'Dark flame frame', frame: [Color(0xFFEDE8DE)], turning: true, edge: FrameKind.darkflame),
  CardStyle('darkedge-red', 'Red dark flame frame', frame: [Color(0xFFFF3030)], turning: true, edge: FrameKind.darkflame),
  CardStyle('darkedge-purple', 'Purple dark flame frame', frame: [Color(0xFFA54CFF)], turning: true, edge: FrameKind.darkflame),
  CardStyle('darkedge-blue', 'Blue dark flame frame', frame: [Color(0xFF3D8CFF)], turning: true, edge: FrameKind.darkflame),
  CardStyle(
    'voidedge',
    'Void frame',
    frame: [Color(0xFF8A2BE2), Color(0xFFD9A6FF), Color(0xFFFBF2FF)],
    turning: true,
    edge: FrameKind.voidedge,
  ),
  CardStyle(
    'blazeedge',
    'Blazing frame',
    frame: [Color(0xFFD7193A), Color(0xFFFF6A1A), Color(0xFFFFC93A), Color(0xFFFFF6D8)],
    turning: true,
    edge: FrameKind.blaze,
  ),
  CardStyle(
    'crackleedge',
    'Lightning frame',
    frame: [Color(0xFF4A5CFF), Color(0xFFB9C8FF), Color(0xFFFFFFFF)],
    turning: true,
    edge: FrameKind.crackle,
  ),
  CardStyle(
    'tideedge',
    'Water frame',
    frame: [Color(0xFF1C6FD1), Color(0xFF3FD0E0), Color(0xFFEFFFFF)],
    turning: true,
    edge: FrameKind.tide,
  ),
  CardStyle('inkedge', 'Ink frame', frame: [Color(0xFFF4EBDD), Color(0xFF16101E)], turning: true, edge: FrameKind.ink),
];

/// Batches of styles that aren't out yet, by the batch's name (letters, digits, spaces, - and _): hidden from
/// everyone but the owners and admins until the owner makes them available (see the top of this file). Add a batch here, e.g.
/// `'gpt-1': upcomingGpt1CardStyles,`.
const Map<String, List<CardStyle>> upcomingCardBatches = {
  'gpt-1': upcomingGpt1CardStyles,
  'gpt-2': upcomingGpt2CardStyles,
  'claude-1': upcomingClaude1CardStyles,
  'claude-2': upcomingClaude2CardStyles,
  'COM': upcomingComCardStyles,
};

/// Every style in the app: those that are out, then every upcoming batch's.
final allCardStyles = [...cardStyles, for (final batch in upcomingCardBatches.values) ...batch];

/// The upcoming batch a style is in; null for one that's out (or not in the app).
String? cardBatchOf(String id) {
  for (final MapEntry(:key, :value) in upcomingCardBatches.entries) {
    if (value.any((s) => s.id == id)) return key;
  }
  return null;
}

/// Whether the pickers show you the style [id] (see [CardAccess]): one that's out unless the owner hid it, one from
/// an upcoming batch once the owner made it available; the owners and admins see them all.
bool cardStyleShown(String id, [CardAccess? access]) {
  final a = access ?? CardAccess.now.value;
  if (a.all) return true;
  return cardBatchOf(id) == null ? !a.hidden.contains(id) : a.added.contains(id);
}

/// What the owners' app tells the server it has (PUT /api/admin/cards/registry): every style with its batch (null:
/// out) and effect, and the effects the Customise menu lists for everyone.
Map<String, dynamic> cardRegistry() => {
  'styles': [
    for (final s in allCardStyles)
      if (!s.custom || s.id == 'custom')
        {'id': s.id, 'batch': cardBatchOf(s.id), 'decor': s.decor == CardDecor.none ? null : s.decor.name},
  ],
  'effects': [
    for (final (_, effects) in CardParts.effectGroups)
      for (final d in effects)
        if (d != CardDecor.none) d.name,
  ],
};

const _roulette = [Color(0xFFC8202F), Color(0xFFC8202F), Color(0xFF16161A), Color(0xFF16161A)];

const _candy = [Color(0xFFE8263A), Color(0xFFE8263A), Color(0xFFFFFFFF), Color(0xFFFFFFFF)];

/// The style called [id]; Plain for none or one this app doesn't know.
CardStyle cardStyleOf(String? id) {
  if (id != null && id.startsWith('mix_')) return CardParts.of(id).style;
  final picked = customCardColors(id);
  if (picked != null) return customCardStyle(picked.$1, picked.$2);
  return allCardStyles.firstWhere((s) => s.id == id, orElse: () => cardStyles.first);
}

/// The gradient a custom card starts with: the first of the role gradients (Sunset).
const defaultCardGradient = (0xFF5F6D, 0xFFC371);

/// Your own gradient behind the card, top colour to bottom (RGB, as roles' colours are), shaded darker so the words
/// on it stay readable, frosted like the other styles. Saved by name as `custom-rrggbb-rrggbb`, so the server keeps it
/// like any other style, and an app from before this shows it as Plain.
CardStyle customCardStyle(int top, int bottom) {
  String hex(int c) => (c & 0xFFFFFF).toRadixString(16).padLeft(6, '0');
  Color rgb(int c) => Color(0xFF000000 | c);
  return CardStyle(
    'custom-${hex(top)}-${hex(bottom)}',
    'Custom gradient',
    // Both white (or nearly): left as they are, a white card with dark words (see [CardStyle.light]).
    colors: isLightCardColor(rgb(top)) && isLightCardColor(rgb(bottom))
        ? [rgb(top), rgb(bottom)]
        : [Color.lerp(rgb(top), Colors.black, .4)!, Color.lerp(rgb(bottom), Colors.black, .72)!],
  );
}

/// The two colours of a custom style's name (top, bottom); null for any other style.
(int, int)? customCardColors(String? id) {
  final m = RegExp(r'^custom-([0-9a-f]{6})-([0-9a-f]{6})$').firstMatch(id ?? '');
  return m == null ? null : (int.parse(m[1]!, radix: 16), int.parse(m[2]!, radix: 16));
}

/// A background or a frame to pick in the Customise menu: the ready-made style it's taken from ([id]) and what it's
/// called there, after what it looks like and not the style it came with (the Christmas style's frame is plain gold).
class CardPick {
  const CardPick(this.id, this.name);
  final String id;
  final String name;
}

/// A card put together in the Customise menu: its colours (any style's background, or your own gradient), a frame
/// (any style's, or none) and an effect, each picked on its own.
///
/// Saved as the style it matches when it's one of the ready-made ones (or `custom-rrggbb-rrggbb` for a gradient on its
/// own), so apps from before this still show it; otherwise as `mix_<colours>_<frame>_<effect>`, which those apps show
/// as Plain.
class CardParts {
  const CardParts({this.colours = 'plain', this.gradient, this.frame, this.decor = CardDecor.none, this.tint});

  /// The id of the style whose background the card has; [customColours] for [gradient].
  final String colours;

  /// Your own gradient (top, bottom; RGB), kept while other colours are picked so it comes back as it was.
  final (int, int)? gradient;

  /// The id of the style whose frame the card has; null for none.
  final String? frame;

  final CardDecor decor;
  final CardTint? tint;

  static const customColours = 'custom';

  /// In [frameGroups], the choice of no frame.
  static const noFrame = 'none';

  /// The styles whose backgrounds a card can have (Plain first), and those whose frames it can. The menu lists only
  /// some of them ([colourGroups], [frameGroups]): the rest look the same as one that's listed.
  /// A style that's only a frame (no background of its own: [colors] null, not Plain) isn't a background.
  static final backgrounds = [
    for (final s in cardStyles)
      if (!s.custom && !(s.colors == null && !s.fromBanner && s.frame != null)) s,
  ];
  static final frames = [
    for (final s in cardStyles) if (s.frame != null) s,
    for (final tint in CardTint.values) ...[
      if (!cardStyles.any((s) => s.id == 'glowedge-${tint.name}'))
        CardStyle('glowedge-${tint.name}', '${tint.label} glow frame',
          frame: [tint.color, Color.lerp(tint.color, Colors.white, .7)!], turning: true, edge: FrameKind.glow),
      if (tint != CardTint.white && !cardStyles.any((s) => s.id == 'darkedge-${tint.name}'))
        CardStyle('darkedge-${tint.name}', '${tint.label} dark flame frame',
          frame: [tint.flame], turning: true, edge: FrameKind.darkflame),
    ],
  ];

  static const polished = ['copper', 'moonstone', 'opal', 'orchid', 'sea-glass', 'solar', 'black-pearl', 'amethyst'];

  /// One tile per design. The selected frame still keeps its exact saved ID.
  String? get frameFamily {
    if (frame?.startsWith('glowedge-') ?? false) return 'glowedge-purple';
    if (frame?.startsWith('darkedge-') ?? false) return 'darkedge';
    if (polished.contains(frame)) return 'copper';
    return frame;
  }

  static List<String> frameVariants(String? family) => switch (family) {
    'glowedge-purple' => [for (final c in CardTint.values) 'glowedge-${c.name}'],
    'darkedge' => [for (final c in CardTint.values) c == CardTint.white ? 'darkedge' : 'darkedge-${c.name}'],
    'copper' => polished,
    _ => const [],
  };

  /// The Colours step of the menu, section by section.
  static const colourGroups = [
    ('Basic', [CardPick('plain', 'Plain'), CardPick('banner', 'Banner colour'), CardPick(customColours, 'Custom gradient')]),
    (
      'Blue',
      [
        CardPick('midnight', 'Midnight'),
        CardPick('snowfall', 'Blue'),
        CardPick('frost', 'Ice blue'),
        CardPick('ocean', 'Ocean'),
        CardPick('aurora', 'Deep teal'),
      ],
    ),
    (
      'Red and purple',
      [
        CardPick('christmas', 'Red'),
        CardPick('jackpot', 'Wine'),
        CardPick('ember', 'Ember'),
        CardPick('sunset', 'Sunset'),
        CardPick('pixel', 'Indigo'),
      ],
    ),
    (
      'Earthy and dark',
      [
        CardPick('forest', 'Forest'),
        CardPick('gingerbread', 'Caramel'),
        CardPick('gold', 'Bronze'),
        CardPick('smoke', 'Graphite'),
        CardPick('neon', 'Black'),
      ],
    ),
    (
      'After dark',
      [
        CardPick('eclipse', 'Eclipse'),
        CardPick('ultraviolet', 'Ultraviolet'),
        CardPick('nebula', 'Nebula'),
        CardPick('blue-hour', 'Blue hour'),
        CardPick('night-train', 'Night train'),
        CardPick('oil-slick', 'Oil slick'),
      ],
    ),
    (
      'Sunlit',
      [
        CardPick('apricot', 'Apricot'),
        CardPick('mulberry', 'Mulberry'),
        CardPick('terracotta', 'Terracotta'),
        CardPick('marigold', 'Marigold'),
        CardPick('rosewood', 'Rosewood'),
        CardPick('peach-dusk', 'Peach dusk'),
      ],
    ),
    (
      'Wild places',
      [
        CardPick('lagoon', 'Lagoon'),
        CardPick('juniper', 'Juniper'),
        CardPick('moss', 'Moss'),
        CardPick('glacier', 'Glacier'),
        CardPick('dunes', 'Dunes'),
        CardPick('deep-sea', 'Deep sea'),
      ],
    ),
    (
      'Soft light',
      [
        CardPick('pearl', 'Pearl'),
        CardPick('porcelain', 'Porcelain'),
        CardPick('mint-milk', 'Mint milk'),
        CardPick('blush', 'Blush'),
        CardPick('lilac-mist', 'Lilac mist'),
        CardPick('lemon-ice', 'Lemon ice'),
      ],
    ),
  ];

  /// The Frame step of the menu, section by section.
  static const frameGroups = [
    ('Simple', [CardPick(noFrame, 'No frame'), CardPick('gingerbread', 'White'), CardPick('sakura', 'Pink'), CardPick('gold', 'Gold')]),
    (
      'Glowing',
      [
        CardPick('jackpot', 'Gold glow'),
        CardPick('neon', 'Neon'),
        CardPick('holo', 'Rainbow'),
        CardPick('ember', 'Fire'),
        CardPick('frost', 'Ice'),
        CardPick('aurora', 'Aurora'),
      ],
    ),
    ('Patterned', [CardPick('candy-cane', 'Candy cane'), CardPick('roulette', 'Red and black'), CardPick('pixel', 'Pixel')]),
    ('Colour options', [CardPick('glowedge-purple', 'Soft glow'), CardPick('darkedge', 'Dark flames'), CardPick('copper', 'Polished')]),
    (
      'Elements',
      [
        CardPick('voidedge', 'Void'),
        CardPick('blazeedge', 'Blazing fire'),
        CardPick('crackleedge', 'Lightning'),
        CardPick('tideedge', 'Water'),
      ],
    ),
    ('Hand-drawn', [CardPick('inkedge', 'Ink')]),
    ('Detail', [CardPick('deco', 'Deco'), CardPick('circuit', 'Circuit'), CardPick('stitch', 'Stitch'), CardPick('orbit', 'Orbit')]),
    ('Jewellery', [
      CardPick('diamonds', 'Diamonds'),
      CardPick('pearls', 'Pearl strand'),
      CardPick('chain', 'Chain'),
      CardPick('rosettes', 'Rosettes'),
    ]),
    ('Rhythm', [
      CardPick('beats', 'Sound bars'),
      CardPick('chevron', 'Fast lane'),
      CardPick('piano', 'Piano keys'),
      CardPick('braid', 'Braided'),
    ]),
    ('Garden', [
      CardPick('ivy', 'Ivy'),
      CardPick('lotus', 'Lotus'),
      CardPick('frostleaf', 'Fern'),
      CardPick('sunburst', 'Sun rays'),
    ]),
  ];

  /// The Effect step of the menu, section by section.
  static const effectGroups = [
    ('Nature', [CardDecor.none, CardDecor.snow, CardDecor.lightning, CardDecor.smoke, CardDecor.fire, CardDecor.water]),
    ('Colour options', [CardDecor.glow, CardDecor.darkflame, CardDecor.dragon]),
    ('Anime', [
      CardDecor.aura,
      CardDecor.seal,
      CardDecor.wings,
      CardDecor.vortex,
      CardDecor.crescent,
      CardDecor.shards,
      CardDecor.fox,
      CardDecor.lotusbloom,
      CardDecor.eclipse,
      CardDecor.speedlines,
      CardDecor.feathers,
      CardDecor.wisps,
    ]),
    ('Night sky', [CardDecor.meteors, CardDecor.stars, CardDecor.borealis, CardDecor.peaks]),
    ('Drifting', [CardDecor.fireflies, CardDecor.blossoms, CardDecor.bubbles, CardDecor.synth]),
    ('Hand-drawn', [CardDecor.inksmoke]),
    ('Energy', [CardDecor.voidorb, CardDecor.blaze]),
    ('Mood', [CardDecor.sadrain, CardDecor.redglare]),
    (
      'Fun and games',
      [CardDecor.lights, CardDecor.dice, CardDecor.slots, CardDecor.cards, CardDecor.roulette, CardDecor.bullets, CardDecor.pixels],
    ),
    ('Living world', [CardDecor.koi, CardDecor.jellies, CardDecor.butterflies, CardDecor.leaves]),
    ('Celebration', [CardDecor.lanterns, CardDecor.hearts, CardDecor.confetti, CardDecor.fireworks]),
    ('After hours', [CardDecor.skyline, CardDecor.equalizer, CardDecor.planets, CardDecor.ripples]),
  ];

  /// The backgrounds and the frames the menu leaves out, each with the listed one that looks the same.
  static const _sameColours = {
    'evergreen': 'forest',
    'dice': 'forest',
    'royal-flush': 'forest',
    'storm': 'midnight',
    'holo': 'neon',
    'waves': 'ocean',
    'sakura': 'sunset',
    'inferno': 'ember',
    'candy-cane': 'ember',
    'roulette': 'ember',
    'shootout': 'gold',
  };
  static const _sameFrames = {
    'christmas': 'gold',
    'royal-flush': 'gold',
    'inferno': 'ember',
    'evergreen': 'ember',
    'storm': 'frost',
    'dice': 'gingerbread',
  };

  /// These parts as the menu lists them: a background or a frame it leaves out becomes the one that looks the same.
  CardParts get listed =>
      CardParts(colours: _sameColours[colours] ?? colours, gradient: gradient, frame: _sameFrames[frame] ?? frame, decor: decor, tint: tint);

  bool get custom => colours == customColours;

  CardParts copyWith({String? colours, (int, int)? gradient, String? frame, bool noFrame = false, CardDecor? decor, CardTint? tint}) =>
      CardParts(
        colours: colours ?? this.colours,
        gradient: gradient ?? this.gradient,
        frame: noFrame ? null : (frame ?? this.frame),
        decor: decor ?? this.decor,
        tint: tint ?? (decor == null || decor == this.decor ? this.tint : null),
      );

  /// The parts of the style saved as [id].
  static CardParts of(String? id) {
    if (customCardColors(id) case final g?) return CardParts(colours: customColours, gradient: g);
    if (id != null && id.startsWith('mix_')) {
      final parts = id.substring(4).split('_');
      if (parts.length == 3) {
        final (effect, tint) = CardDecor._saved[parts[2]] ?? (CardDecor.none, null);
        final g = customCardColors('custom-${parts[0]}');
        final colours = g != null ? customColours : (backgrounds.any((s) => s.id == parts[0]) ? parts[0] : 'plain');
        return CardParts(
          colours: colours,
          gradient: g,
          frame: frames.any((s) => s.id == parts[1]) ? parts[1] : null,
          decor: effect,
          tint: tint,
        );
      }
      return const CardParts();
    }
    final s = allCardStyles.firstWhere((s) => s.id == id && !s.custom, orElse: () => cardStyles.first);
    return CardParts(colours: s.id, frame: s.frame != null ? s.id : null, decor: s.decor);
  }

  /// The name it's saved by; null for the plain card.
  String? get id {
    String hex(int c) => (c & 0xFFFFFF).toRadixString(16).padLeft(6, '0');
    final g = gradient ?? defaultCardGradient;
    if (custom) {
      final pair = '${hex(g.$1)}-${hex(g.$2)}';
      return frame == null && decor == CardDecor.none ? 'custom-$pair' : 'mix_${pair}_${frame ?? 'none'}_${decor.savedName(tint)}';
    }
    for (final s in allCardStyles) {
      if (s.custom || s.id != colours) continue;
      if ((s.frame != null ? s.id : null) == frame && s.decor == decor) return s.plain ? null : s.id;
    }
    return 'mix_${colours}_${frame ?? 'none'}_${decor.savedName(tint)}';
  }

  /// The card these parts make.
  CardStyle get style {
    final g = gradient ?? defaultCardGradient;
    // A style of a batch that isn't out (picked whole) isn't one of the menu's parts: its own colours and frame.
    final bg = custom
        ? customCardStyle(g.$1, g.$2)
        : backgrounds.where((s) => s.id == colours).firstOrNull ??
              allCardStyles.firstWhere((s) => s.id == colours, orElse: () => cardStyles.first);
    final f = frames.where((s) => s.id == frame).firstOrNull ?? allCardStyles.where((s) => s.id == frame).firstOrNull;
    return CardStyle(
      id ?? 'plain',
      'Custom',
      colors: bg.colors,
      fromBanner: bg.fromBanner,
      frame: f?.frame,
      turning: f?.turning ?? false,
      glow: f?.glow ?? false,
      edge: f?.edge ?? FrameKind.line,
      decor: decor,
      tint: tint ?? decor.defaultTint,
    );
  }
}

/// A profile card in its style: [child] on the style's background, in its frame. [radius]: the card's corners.
class StyledCard extends StatefulWidget {
  const StyledCard({
    super.key,
    required this.style,
    required this.banner,
    required this.child,
    this.radius = 18,
    this.blur = true,
    this.fade,
  });
  final CardStyle style;
  final Color banner;
  final Widget child;
  final double radius;

  /// The card fades in and out with this. Its blur grows with it instead: inside a fade it would see nothing of what's
  /// behind until that's over, and come in all at once.
  final Animation<double>? fade;

  /// Blurs what's behind the card (a see-through theme). Off for the small samples in the style picker: thirty-odd
  /// blurs redrawn on every scroll frame is what made Settings → Profile lag, and nothing readable is behind them.
  final bool blur;

  @override
  State<StyledCard> createState() => _StyledCardState();
}

class _StyledCardState extends State<StyledCard> with SingleTickerProviderStateMixin {
  // One clock for all visible cards, paced independently of gestures on Android.
  static final _turn = SlowClock(const Duration(seconds: 6), effect: true, displaySync: true);

  /// Whether any of the card is inside the list it's in (always true outside one). A card scrolled out of sight
  /// doesn't follow the clock, so it isn't redrawn for nobody.
  bool _onScreen = true;
  ScrollPosition? _scroll;
  bool _checkQueued = false;

  /// What plays once each time the card opens (the die's roll, the slot machine's spin...), landing on [_face] (the
  /// die) or what [_seed] picks (the reels, the suit, the number).
  AnimationController? _roll;

  /// Where an effect behind the card's text is drawn: [CardEffectOver] draws its part of it again over the banner.
  final _behind = _EffectArea();
  int _face = 1;
  int _seed = 0;

  @override
  void initState() {
    super.initState();
    _Layers.hold();
    _open();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scroll = Scrollable.maybeOf(context)?.position;
    if (scroll != _scroll) {
      _scroll?.removeListener(_queueCheck);
      _scroll = scroll?..addListener(_queueCheck);
    }
    _queueCheck();
  }

  @override
  void didUpdateWidget(StyledCard old) {
    super.didUpdateWidget(old);
    if (widget.style.decor != old.style.decor) {
      _behind.dispose();
      _open();
    }
    _queueCheck();
  }

  /// Looks again once the frame is drawn (a scroll can move the list mid-layout, when nothing may be measured).
  void _queueCheck() {
    if (_checkQueued || !widget.style.moving || _scroll == null) return;
    _checkQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkQueued = false;
      if (mounted) _checkOnScreen();
    });
  }

  void _checkOnScreen() {
    final scrollable = Scrollable.maybeOf(context);
    final box = context.findRenderObject();
    final view = scrollable?.context.findRenderObject();
    if (scrollable == null || box is! RenderBox || view is! RenderBox || !box.attached || !view.attached) return;
    if (!box.hasSize || !view.hasSize) return;
    final rect = MatrixUtils.transformRect(box.getTransformTo(view), Offset.zero & box.size);
    final onScreen = rect.overlaps(Offset.zero & view.size);
    if (onScreen == _onScreen) return;
    setState(() => _onScreen = onScreen);
    // The opening (a roll, a spin) waits too, and plays on from where it was once the card comes back into sight.
    final roll = _roll;
    if (roll == null || widget.style.decor.opening == null) return;
    if (!onScreen) {
      roll.stop();
    } else if (roll.value < 1) {
      roll.forward();
    }
  }

  void _open() {
    final opening = widget.style.decor.opening;
    if (opening == null) {
      _roll?.stop();
      return;
    }
    final random = Random();
    _face = random.nextInt(6) + 1;
    _seed = random.nextInt(1 << 30);
    final roll = _roll ??= AnimationController(vsync: this);
    roll.duration = opening;
    roll.forward(from: 0);
  }

  @override
  void dispose() {
    _scroll?.removeListener(_queueCheck);
    _behind.dispose();
    _Layers.release();
    _roll?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final style = widget.style;
    final colors = style.background(widget.banner);
    final decor = style.decor;
    final behind = decor.behind;
    // The card's contents in a layer of their own: an effect drawing its next frame doesn't draw the text and the
    // pictures on the card again with it.
    // On a white card, dark words and icons.
    final light = style.light(widget.banner);
    final content = RepaintBoundary(
      child: CardTone(
        light: light,
        child: !light
            ? widget.child
            : Theme(
                data: CardTone.lightTheme(Theme.of(context)),
                child: DefaultTextStyle.merge(
                  style: const TextStyle(color: CardTone.lightInk),
                  child: IconTheme.merge(data: const IconThemeData(color: CardTone.lightInk), child: widget.child),
                ),
              ),
      ),
    );
    final box = DecoratedBox(
      decoration: BoxDecoration(
        color: colors == null ? panelColor : null,
        gradient: colors == null
            ? null
            : LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: colors),
      ),
      child: behind
          ? RepaintBoundary(
              key: _behind.key,
              child: CustomPaint(
                painter: _BehindPainter(_behind, (decor, style.tint), widget.radius, light, _onScreen ? whileShown(context, _turn) : null),
                child: _CardEffectScope(
                  decor: (decor, style.tint),
                  area: _behind,
                  radius: widget.radius,
                  moving: _onScreen,
                  outerScroll: _scroll,
                  child: content,
                ),
              ),
            )
          : content,
    );
    // With a see-through theme the card's colours let what's behind show through: blur it, so text under the card
    // can't be read through it.
    // Only where the card is see-through: behind solid colours the blur can't be seen, and a moving card would have
    // it worked out again for every frame.
    final solid = colors == null ? panelColor.a >= 1 : colors.every((c) => c.a >= 1);
    final fade = widget.fade;
    Widget faded(Widget part) => fade == null ? part : FadeTransition(opacity: fade, child: part);
    Widget blurred(double part, Widget child) =>
        BackdropFilter(enabled: part > 0, filter: ImageFilter.blur(sigmaX: 30 * part, sigmaY: 30 * part), child: child);
    // Keep text under a translucent card unreadable without re-blurring
    // the whole chat on every Android sheet or decoration frame.
    final body = ClipRRect(
      borderRadius: BorderRadius.circular(widget.radius),
      child: !widget.blur || solid
          ? faded(box)
          : defaultTargetPlatform == TargetPlatform.android
          ? faded(ColoredBox(color: panelColor.withValues(alpha: 1), child: box))
          : LargeBlur(
              child: fade == null
                  ? blurred(1, box)
                  : Stack(
                      fit: StackFit.passthrough,
                      children: [
                        Positioned.fill(
                          child: AnimatedBuilder(
                            animation: fade,
                            // (Slowly at first: a little blur already takes away most of what small text shows.)
                            builder: (_, _) => blurred(fade.value * fade.value, const SizedBox.expand()),
                          ),
                        ),
                        faded(box),
                      ],
                    ),
            ),
    );
    final frame = style.frame;
    if (frame == null && (decor == CardDecor.none || (behind && !decor.front))) return body;
    // What's drawn over the card: its frame and an effect that isn't behind the text. It follows the clock only if
    // one of them moves (an effect behind the text draws itself, above).
    // Reels can pulse after a win and the wheel keeps spinning. The die
    // and dealt cards only need the opening controller.
    // An effect behind the text with a layer in front of it too ([CardDecor.front]) draws that layer here.
    final looping = (!behind || decor.front) && switch (decor) {
      CardDecor.none || CardDecor.dice || CardDecor.cards => false,
      CardDecor.slots => _Frame._slotOutcome(_seed).won,
      _ => true,
    };
    final moving = (style.turning && frame != null) || looping;
    // Give the painter real space for the halo without enlarging the card or its hit target.
    final outside = frame != null && (style.glow || (style.edge != FrameKind.line && style.edge != FrameKind.pixel));
    final margin = outside ? 48.0 : 0.0;
    return Stack(
      alignment: Alignment.topLeft,
      fit: StackFit.passthrough,
      clipBehavior: Clip.none,
      children: [
        body,
        Positioned.fill(
          left: -margin,
          top: -margin,
          right: -margin,
          bottom: -margin,
          child: IgnorePointer(
            child: faded(
              RepaintBoundary(
                child: CustomPaint(
                  painter: _LiveFrame(
                    style, widget.radius, _face, _seed, _roll ?? kAlwaysCompleteAnimation, margin,
                    moving && _onScreen ? whileShown(context, _turn) : null,
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Only invalidate paint on a tick. The card contents and widget tree stay put.
class _LiveFrame extends CustomPainter {
  _LiveFrame(this.style, this.radius, this.face, this.seed, this.roll, this.margin, Listenable? clock)
      : super(
          repaint: style.decor.isScene
              ? Listenable.merge([clock, _Paintings.changes])
              : style.decor.opening == null
              ? clock
              : (clock == null ? roll : Listenable.merge([clock, roll])),
        );

  final CardStyle style;
  final double radius;
  final int face;
  final int seed;
  final Animation<double> roll;
  final double margin;

  @override
  void paint(Canvas canvas, Size size) {
    final phase = _StyledCardState._turn.value;
    _Frame(
      style.frame, style.turning ? phase : 0,
      margin: margin,
      glow: style.glow,
      edge: style.edge,
      radius: radius,
      decor: style.decor.behind && !style.decor.front ? CardDecor.none : style.decor,
      layer: style.decor.behind ? _Layer.front : _Layer.behind,
      time: phase,
      roll: roll.value,
      face: face,
      seed: seed,
    ).paint(canvas, size);
  }

  @override
  bool shouldRepaint(_LiveFrame old) =>
      style != old.style || radius != old.radius || face != old.face || seed != old.seed || roll != old.roll;
}

typedef _Effect = (CardDecor, CardTint?);

/// The banner and body share one recording per card. Replaying a clipped
/// picture also lets the banner scroll without rebuilding the scene.
class _EffectArea {
  final key = GlobalKey();
  int _overlays = 0;
  Picture? _picture;
  (Size, _Effect, double, double, Rect?, bool, int)? _last;

  /// Where the person's banner is on the card, once its [CardEffectOver] has drawn. The batches' scenes
  /// ([CardDecor.isPrivate]) are laid out for a short banner, as in the pickers: on a card with a taller one (a
  /// profile) they're moved down to its bottom edge, and claude-1's leave their backdrop out of the banner.
  Rect? banner;

  /// The banner itself, for as long as the card has one (also once a scene has faded off it).
  _RenderBannerCover? _cover;
  Rect? _coverDrawn;

  /// Notify the background painter after layout, once the new banner position is known.
  final bannerChanges = ValueNotifier(0);

  /// The person keeps their banner in view: a scene that would cover it ([CardDecor.coversBanner]) is drawn below it instead of over it.
  bool bannerClear = false;

  void setBanner(Rect at, CardDecor decor, bool clear) {
    if (banner == at && bannerClear == clear) return;
    banner = at;
    bannerClear = clear;
    if (!decor._usesBanner) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => bannerChanges.value++);
  }

  void removeOverlay() {
    if (--_overlays == 0) dispose();
  }

  set cover(_RenderBannerCover? value) {
    if (value == _cover) return;
    _cover = value;
    bannerChanges.value++;
  }

  /// Where the banner is on the card at this moment (unlike [banner], which only follows it while an effect is drawn
  /// over it); null when that can't be told.
  Rect? get _coverAt {
    final cover = _cover, card = key.currentContext?.findRenderObject();
    if (cover == null || !cover.hasSize || card is! RenderBox || !card.attached) return null;
    final at = MatrixUtils.getAsTranslation(cover.getTransformTo(card));
    return at == null ? null : at & cover.size;
  }

  /// The banner was drawn again. If it isn't where the card last left the effect out (the banner was laid out anew,
  /// and nothing on the card moves), the card is drawn again too.
  void coverPainted() {
    if (_coverAt == _coverDrawn) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_coverAt != _coverDrawn) bannerChanges.value++;
    });
  }

  /// The card's own copy of the effect. What's under the banner can't be seen, so it's left out: the banner is solid,
  /// or has a COM scene over it that covers it completely. Otherwise the busiest part of every scene would be drawn
  /// twice, or for nothing.
  void drawBehind(Canvas canvas, Size size, _Effect decor, double radius, double time) {
    final at = _coverDrawn = _coverAt;
    final covered = at != null &&
        (_cover!.solid || (decor.$1.coversBanner && !bannerClear && _overlays > 0)) &&
        at.top <= 0 && at.left <= 0 && at.right >= size.width;
    canvas.save();
    // A pixel into the banner: its last row can be half drawn.
    if (covered) canvas.clipRect(Rect.fromLTRB(0, at.bottom.floorToDouble() - 1, size.width, size.height), doAntiAlias: false);
    draw(canvas, size, decor, radius, time);
    canvas.restore();
  }

  void draw(Canvas canvas, Size size, _Effect decor, double radius, double time) {
    final next = (size, decor, radius, time, decor.$1._usesBanner ? banner : null, bannerClear, _Paintings.changes.value);
    if (_last != next) {
      final frame = _Frame(null, 0, glow: false, radius: radius, decor: decor.$1, tint: decor.$2, time: time, banner: next.$5, bannerClear: next.$6);
      // A card without a banner, or one whose scene has faded, has no second consumer of the picture.
      if (_overlays == 0) return frame.paint(canvas, size);
      final recorder = PictureRecorder();
      frame.paint(Canvas(recorder), size);
      _picture?.dispose();
      _picture = recorder.endRecording();
      _last = next;
    }
    canvas.drawPicture(_picture!);
  }

  void dispose() {
    _picture?.dispose();
    _picture = null;
    _last = null;
  }
}

class _BehindPainter extends CustomPainter {
  _BehindPainter(this.area, this.decor, this.radius, this.light, Listenable? clock)
      : super(repaint: Listenable.merge([clock, area.bannerChanges, if (decor.$1.isScene) _Paintings.changes]));
  final _EffectArea area;
  final _Effect decor;
  final double radius;
  final bool light;

  @override
  void paint(Canvas canvas, Size size) {
    area.drawBehind(canvas, size, decor, radius, _StyledCardState._turn.value);
    // Keep dark text legible even as black flames cross a pale card.
    // The banner replays the original picture without this wash.
    if (light) {
      canvas.drawRRect(RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius)),
          Paint()..color = const Color(0x99FFFFFF));
    }
  }

  @override
  bool shouldRepaint(_BehindPainter old) =>
      old.area != area || old.decor != decor || old.radius != radius || old.light != light;
}

/// Given by a card with an effect behind its text to its contents, for [CardEffectOver].
class _CardEffectScope extends InheritedWidget {
  const _CardEffectScope({
    required this.decor,
    required this.area,
    required this.radius,
    required this.moving,
    this.outerScroll,
    required super.child,
  });
  final _Effect decor;

  /// The list the whole card is in: scrolling it moves the banner and the effect together, so the effect over the
  /// banner needn't be drawn again for it (only for a list inside the card).
  final ScrollPosition? outerScroll;

  /// Where the card draws the effect (the whole card).
  final _EffectArea area;
  final double radius;

  /// Whether the effect moves now (the card is in sight).
  final bool moving;

  @override
  bool updateShouldNotify(_CardEffectScope old) =>
      old.decor != decor || old.area != area || old.radius != radius || old.moving != moving || old.outerScroll != outerScroll;
}

/// A styled card's banner: the card's effect, which is drawn behind the card's text so it can be read, is drawn
/// over this too, so a banner picture or GIF doesn't hide it. It's drawn right on top of [child] and under whatever
/// comes after it (the profile picture, which overlaps the banner, stays in front of the flames).
class CardEffectOver extends StatefulWidget {
  const CardEffectOver({super.key, required this.child, this.keepScene = false});
  final bool keepScene;
  final Widget child;

  /// How long a full scene (one that fills the top of the card) plays over the banner when the card opens, before it
  /// fades away so the person's own banner shows.
  static const sceneShown = Duration(milliseconds: 4500);
  static const sceneFade = Duration(milliseconds: 1200);

  @override
  State<CardEffectOver> createState() => _CardEffectOverState();
}

class _CardEffectOverState extends State<CardEffectOver> with SingleTickerProviderStateMixin {
  AnimationController? _fade;
  Timer? _wait;
  CardDecor? _scene;

  void _play(CardDecor? scene, bool still) {
    if (scene == _scene) return;
    _scene = scene;
    _wait?.cancel();
    if (scene == null) {
      _fade?.stop();
      return;
    }
    final fade = _fade ??= AnimationController(vsync: this, duration: CardEffectOver.sceneFade);
    fade.value = still ? 0 : 1;
    if (still) return;
    _wait = Timer(CardEffectOver.sceneShown, () {
      if (mounted) fade.reverse();
    });
  }

  @override
  void dispose() {
    _wait?.cancel();
    _fade?.dispose();
    super.dispose();
  }

  /// Whether nothing shows through [banner]: its colour can be see-through. A banner this doesn't know isn't taken
  /// for solid.
  static bool _solid(Widget banner) => switch (banner) {
    ProfileBanner() => ProfileBanner.colorOf(banner.username, banner.look).a == 1,
    ColoredBox() => banner.color.a == 1,
    Container(margin: null, transform: null) => banner.color?.a == 1,
    _ => false,
  };

  @override
  Widget build(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<_CardEffectScope>();
    final position = Scrollable.maybeOf(context)?.position;
    // Scrolling inside the card moves the banner over the effect: drawn again then too. Not for the list the whole
    // card is in (that redrew the effect on every scroll step for nothing).
    final scroll = position == scope?.outerScroll ? null : position;
    final decor = scope?.decor.$1;
    // A COM card, or one of claude-2's, either covers the banner for good or leaves it alone.
    // Only temporary scenes need a timer. Switching to a permanent scene also cancels a pending fade.
    // Keep an earned scene moving over a plain swatch. Reveal personal pictures as usual.
    final photo = widget.child is ProfileBanner ? widget.child as ProfileBanner : null;
    final reveal = decor?.coversBanner != true || photo?.look?.banner != null || photo?.picture != null;
    final clear = decor?.coversBanner == true && reveal && !widget.keepScene;
    _play(reveal && !clear && !widget.keepScene && decor != null && decor.scene ? decor : null,
        MediaQuery.disableAnimationsOf(context));
    Widget? over;
    if (scope != null) {
      over = _EffectOver(
        decor: scope.decor,
        area: scope.area,
        radius: scope.radius,
        clear: clear,
        clock: scope.moving && !clear ? whileShown(context, _StyledCardState._turn) : null,
        scroll: scroll,
      );
      if (_scene != null) {
        over = _SceneFade(animation: _fade!, child: over);
      }
    }
    return Stack(
      fit: StackFit.passthrough,
      children: [
        if (scope == null)
          widget.child
        else
          _BannerCover(area: scope.area, solid: _solid(widget.child), scroll: scroll, child: widget.child),
        if (over != null) Positioned.fill(child: IgnorePointer(child: over)),
      ],
    );
  }
}

/// Tells the card where the banner is, so the effect isn't drawn underneath it (see [_EffectArea.drawBehind]).
class _BannerCover extends SingleChildRenderObjectWidget {
  const _BannerCover({required this.area, required this.solid, this.scroll, required super.child});
  final _EffectArea area;
  final bool solid;
  final Listenable? scroll;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderBannerCover(area, solid, scroll);

  @override
  void updateRenderObject(BuildContext context, _RenderBannerCover renderObject) => renderObject
    ..area = area
    ..solid = solid
    ..scroll = scroll;
}

class _RenderBannerCover extends RenderProxyBox {
  _RenderBannerCover(this._area, this._solid, this._scroll);

  _EffectArea _area;
  set area(_EffectArea value) {
    if (value == _area) return;
    if (attached) _leave();
    _area = value;
    if (attached) _area.cover = this;
  }

  bool _solid;
  bool get solid => _solid;
  set solid(bool value) {
    if (value == _solid) return;
    _solid = value;
    _changed();
  }

  /// The list inside the card, if the banner is in one: the card is drawn again as it scrolls, also when nothing else
  /// on it moves.
  Listenable? _scroll;
  set scroll(Listenable? value) {
    if (value == _scroll) return;
    if (attached) _scroll?.removeListener(_changed);
    _scroll = value;
    if (attached) _scroll?.addListener(_changed);
  }

  void _changed() {
    if (attached) _area.bannerChanges.value++;
  }

  // The next banner can be there before this one has gone.
  void _leave() {
    if (_area._cover == this) _area.cover = null;
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _area.cover = this;
    _scroll?.addListener(_changed);
  }

  @override
  void detach() {
    _leave();
    _scroll?.removeListener(_changed);
    super.detach();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    super.paint(context, offset);
    _area.coverPainted();
  }
}

/// Update opacity in the render layer. Remove the overlay and its clock listener when the fade finishes.
class _SceneFade extends StatusTransitionWidget {
  const _SceneFade({required super.animation, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      animation.isDismissed ? const SizedBox.shrink() : FadeTransition(opacity: animation, child: child);
}

class _EffectOver extends LeafRenderObjectWidget {
  const _EffectOver({required this.decor, required this.area, required this.radius, this.clear = false, this.clock, this.scroll});
  final bool clear;
  final _Effect decor;
  final _EffectArea area;
  final double radius;
  final Listenable? clock;
  final Listenable? scroll;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderEffectOver(decor, area, radius, clear, clock, scroll);

  @override
  void updateRenderObject(BuildContext context, _RenderEffectOver renderObject) => renderObject
    ..decor = decor
    ..area = area
    ..radius = radius
    ..clear = clear
    ..clock = clock
    ..scroll = scroll;
}

/// Draws the part of a card's effect that's where this is on the card. Its own layer, so drawing it again doesn't
/// draw the banner and the rest of the card again; clicks go through it.
class _RenderEffectOver extends RenderBox {
  _RenderEffectOver(this._decor, this._area, this._radius, this._clear, this._clock, this._scroll);

  bool _clear;
  set clear(bool value) {
    if (value == _clear) return;
    _clear = value;
    markNeedsPaint();
  }

  _Effect _decor;
  set decor(_Effect value) {
    if (value == _decor) return;
    _decor = value;
    markNeedsPaint();
  }

  _EffectArea _area;
  set area(_EffectArea value) {
    if (value == _area) return;
    if (attached) _area.removeOverlay();
    _area = value;
    if (attached) _area._overlays++;
    markNeedsPaint();
  }

  double _radius;
  set radius(double value) {
    if (value == _radius) return;
    _radius = value;
    markNeedsPaint();
  }

  Listenable? _clock;
  set clock(Listenable? value) {
    if (value == _clock) return;
    if (attached) _clock?.removeListener(markNeedsPaint);
    _clock = value;
    if (attached) _clock?.addListener(markNeedsPaint);
  }

  Listenable? _scroll;
  set scroll(Listenable? value) {
    if (value == _scroll) return;
    if (attached) _scroll?.removeListener(markNeedsPaint);
    _scroll = value;
    if (attached) _scroll?.addListener(markNeedsPaint);
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _area._overlays++;
    _clock?.addListener(markNeedsPaint);
    _scroll?.addListener(markNeedsPaint);
    _Paintings.changes.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _area.removeOverlay();
    _clock?.removeListener(markNeedsPaint);
    _scroll?.removeListener(markNeedsPaint);
    _Paintings.changes.removeListener(markNeedsPaint);
    super.detach();
  }

  @override
  bool get isRepaintBoundary => true;

  @override
  bool get sizedByParent => true;

  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.biggest;

  @override
  bool hitTestSelf(Offset position) => false;

  @override
  void paint(PaintingContext context, Offset offset) {
    final time = _StyledCardState._turn.value;
    final card = _area.key.currentContext?.findRenderObject();
    if (card is! RenderBox || !card.attached || !card.hasSize) return;
    // Where this is on the card.
    final at = MatrixUtils.transformPoint(getTransformTo(card), Offset.zero);
    _area.setBanner(at & size, _decor.$1, _clear);
    if (_clear) return;
    final canvas = context.canvas;
    canvas.save();
    canvas.translate(offset.dx - at.dx, offset.dy - at.dy);
    // Not smoothed, and a pixel past the banner's bottom: the banner's own half-drawn edge row showed as a line
    // across the scene.
    canvas.clipRect(Rect.fromLTWH(at.dx, at.dy, size.width, size.height + 1), doAntiAlias: false);
    _area.draw(canvas, card.size, _decor, _radius, time);
    canvas.restore();
  }
}

/// How tall the banner is, as a share of the card's width, on the cards the batches' scenes were made on (the
/// pickers' samples and the Customise preview).
const privateBannerShare = .2;

enum _DragonKind { water, fire, lightning }

/// Which part of an effect with a layer in front of the card ([CardDecor.front]) is drawn: what's behind the words,
/// what passes over them, or both at once (the picker's stills).
enum _Layer { behind, front, both }

typedef _FlameRoot = ({double phase, double length, double variation, double width, Offset way, Offset outer});

class _Frame extends CustomPainter {
  _Frame(
    this.colors,
    this.turn, {
    required this.glow,
    this.margin = 0,
    this.edge = FrameKind.line,
    required this.radius,
    this.decor = CardDecor.none,
    this.tint,
    this.time = 0,
    this.roll = 1,
    this.face = 1,
    this.seed = 0,
    this.layer = _Layer.behind,
    this.banner,
    this.bannerClear = false,
    super.repaint,
  });
  final bool bannerClear;
  final List<Color>? colors;

  /// Where the person's banner is on the card, if it has one and the effect leaves room for it (see
  /// [_EffectArea.banner]).
  final Rect? banner;

  /// For an effect with a layer in front of the card; the others have one layer and ignore it.
  final _Layer layer;
  final double turn;
  final double margin;
  final bool glow;
  final FrameKind edge;
  final double radius;
  final CardDecor decor;

  final CardTint? tint;
  Color get _accent => (tint ?? decor.defaultTint!).color;

  /// Where the card's loop is, 0 to 1 (it repeats every few seconds).
  final double time;

  /// How far the die's roll is, 0 to 1, and the face it lands on.
  final double roll;
  final int face;

  /// Picks how the slot machine, the cards and the roulette wheel land.
  final int seed;

  static const _bulbs = [Color(0xFFFF4D4D), Color(0xFF4DFF88), Color(0xFFFFD84D), Color(0xFF4DB8FF)];

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.translate(margin, margin);
    _paintCard(canvas, Size(size.width - 2 * margin, size.height - 2 * margin));
    canvas.restore();
  }

  void _paintCard(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.save();
    canvas.clipRRect(RRect.fromRectAndRadius(rect, Radius.circular(radius)));
    switch (decor) {
      case _ when decor.isCom:
        _paintCom(canvas, size, decor, time, banner, bannerClear);
      case _ when decor.isScene:
        _paintScene(canvas, size, decor, time, banner, bannerClear);
      case CardDecor.snow:
        _snow(canvas, size);
      case CardDecor.lights:
        _lights(canvas, size);
      case CardDecor.lightning:
        _lightning(canvas, size);
      case CardDecor.smoke:
        _smoke(canvas, size);
      case CardDecor.inksmoke:
        _inkSmoke(canvas, size);
      case CardDecor.voidorb:
        _voidOrb(canvas, size);
      case CardDecor.blaze:
        _blaze(canvas, size);
      case CardDecor.dragon:
        _dragon(canvas, size, switch (tint ?? CardTint.blue) {
          CardTint.orange || CardTint.red || CardTint.gold || CardTint.rose => _DragonKind.fire,
          CardTint.purple || CardTint.pink || CardTint.lime || CardTint.white => _DragonKind.lightning,
          _ => _DragonKind.water,
        });
      case CardDecor.glow:
        _glowPetals(canvas, size, _accent);
      case CardDecor.sadrain:
        _sadRain(canvas, size);
      case CardDecor.darkflame:
        _darkFlames(canvas, size, (tint ?? CardTint.white).flame);
      case CardDecor.aura:
      case CardDecor.seal:
      case CardDecor.wings:
      case CardDecor.vortex:
      case CardDecor.crescent:
      case CardDecor.shards:
      case CardDecor.fox:
      case CardDecor.lotusbloom:
      case CardDecor.eclipse:
      case CardDecor.speedlines:
      case CardDecor.feathers:
      case CardDecor.wisps:
        _anime(canvas, size);
      case CardDecor.redglare:
        _redGlare(canvas, size);
      case CardDecor.fire:
        _fire(canvas, size);
      case CardDecor.water:
        _water(canvas, size);
      case CardDecor.dice:
        _dice(canvas, size);
      case CardDecor.slots:
        _slots(canvas, size);
      case CardDecor.cards:
        _cards(canvas, size);
      case CardDecor.roulette:
        _roulette(canvas, size);
      case CardDecor.bullets:
        _bullets(canvas, size);
      case CardDecor.pixels:
        _pixels(canvas, size);
      case CardDecor.meteors || CardDecor.stars || CardDecor.fireflies || CardDecor.blossoms || CardDecor.bubbles:
        _drift(canvas, size);
      case CardDecor.borealis || CardDecor.peaks || CardDecor.synth:
        _horizon(canvas, size);
      case CardDecor.koi || CardDecor.jellies || CardDecor.butterflies || CardDecor.leaves:
        _wildlife(canvas, size);
      case CardDecor.lanterns || CardDecor.hearts || CardDecor.confetti || CardDecor.fireworks:
        _celebration(canvas, size);
      case CardDecor.skyline || CardDecor.equalizer || CardDecor.planets || CardDecor.ripples:
        _nightlife(canvas, size);
      case CardDecor.none:
        break;
      default:
        // The private effects (see [CardDecor.isPrivate]), each batch with its own painter.
        // Made for the pickers' short banner (a fifth of the card's width): on a card whose banner is taller (a
        // profile), the scene is moved down to the banner's bottom edge so what's meant to sit under the banner does.
        final b = banner;
        // Only gpt-2's, which stay over the banner: the full scenes (gpt-1, claude-1) play once and fade from it.
        final down = b == null || !decor.name.startsWith('gpt2') ? 0.0 : b.bottom - size.width * privateBannerShare;
        final at = down > 1 ? down : 0.0;
        canvas.save();
        canvas.translate(0, at);
        // Never less than the scene's own height ([gpt2MinHeight]), which would squash it: its bottom runs off the
        // card instead.
        final area = Size(size.width, max(size.height - at, size.width / 340 * gpt2MinHeight));
        // Moved, the scene's top edge would cut a line across the banner: it fades in there instead.
        final fade = min(at, size.width * .05);
        if (at > 0) canvas.saveLayer(Rect.fromLTRB(0, -at, area.width, area.height), Paint());
        if (_claude1Effects.containsKey(decor)) {
          _claude1(
            canvas,
            area,
            // The part of the banner on the moved scene (and just above it, so no seam shows at its top).
            b == null ? null : Rect.fromLTRB(b.left, at > 0 ? -2 : b.top, b.right, b.bottom - at),
          );
        } else {
          _paintPrivate(canvas, area, decor, time);
        }
        if (at > 0) {
          canvas.drawRect(
            Rect.fromLTRB(0, -at, area.width, fade),
            Paint()
              ..blendMode = BlendMode.dstIn
              ..shader = LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: const [Color(0x00000000), Color(0x00000000), Color(0xFF000000)],
                stops: [0, at / (at + fade), 1],
              ).createShader(Rect.fromLTRB(0, -at, area.width, fade)),
          );
          canvas.restore();
        }
        canvas.restore();
    }
    canvas.restore();
    final colors = this.colors;
    if (colors == null) return;
    switch (edge) {
      case FrameKind.line:
        break;
      case FrameKind.pixel:
        _pixelFrame(canvas, size, colors);
        return;
      case FrameKind.diamonds || FrameKind.pearls || FrameKind.chain || FrameKind.rosettes:
      case FrameKind.beats || FrameKind.chevron || FrameKind.piano || FrameKind.braid:
      case FrameKind.ivy || FrameKind.lotus || FrameKind.frostleaf || FrameKind.sunburst:
        _motifEdge(canvas, size, colors);
        return;
      case FrameKind.deco || FrameKind.circuit || FrameKind.stitch || FrameKind.orbit:
        _detailEdge(canvas, size, colors);
        return;
      case FrameKind.glow:
        _glowEdge(canvas, size, colors);
        return;
      case FrameKind.darkflame:
        _darkFlameEdge(canvas, size, colors);
        return;
      case FrameKind.voidedge:
        _voidEdge(canvas, size, colors);
        return;
      case FrameKind.blaze:
        _blazeEdge(canvas, size, colors);
        return;
      case FrameKind.crackle:
        _crackleEdge(canvas, size, colors);
        return;
      case FrameKind.tide:
        _tideEdge(canvas, size, colors);
        return;
      case FrameKind.ink:
        _inkEdge(canvas, size, colors);
        return;
    }
    final shader = SweepGradient(
      colors: colors,
      transform: GradientRotation(turn * 2 * pi),
    ).createShader(rect);
    final border = RRect.fromRectAndRadius(rect.deflate(1.5), Radius.circular(radius));
    if (glow) {
      final width = 7 * _scale(size) + 2;
      if (!_keptTurningGlow(canvas, border, colors, turn, width)) {
        _rimGlow(canvas, border, Colors.white, width, shader: shader);
      }
    }
    canvas.drawRRect(
      border,
      Paint()
        ..shader = shader
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3,
    );
  }

  void _detailEdge(Canvas canvas, Size size, List<Color> colors) {
    final s = _scale(size);
    final rect = (Offset.zero & size).deflate(2);
    final rim = RRect.fromRectAndRadius(rect, Radius.circular(max(0, radius - 2)));
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..color = colors.first;
    canvas.drawRRect(rim, pen);
    final dots = Paint()..color = colors.last;
    if (edge == FrameKind.deco) {
      canvas.drawRRect(rim.deflate(4 * s), pen..strokeWidth = .8);
      final rimPoints = _edgePoints(size, 2 + 4 * s, 3);
      for (final offset in [0.0, .5]) {
        final (p, _) = _along(rimPoints, (turn + offset) * rimPoints.length);
        _halo(canvas, p, 5 * s, colors.first);
        canvas.drawCircle(p, 1 + s, dots);
      }
      for (final x in [-1, 1]) {
        for (final y in [-1, 1]) {
          canvas.save();
          canvas.translate(size.width * (1 - x) / 2, size.height * (1 - y) / 2);
          canvas.scale(x * s, y * s);
          final motif = Path()
            ..moveTo(8, 41)
            ..lineTo(8, 20)
            ..lineTo(20, 8)
            ..lineTo(41, 8)
            ..moveTo(16, 23)
            ..lineTo(23, 16)
            ..lineTo(16, 9)
            ..lineTo(9, 16)
            ..close();
          canvas.drawPath(motif, pen..strokeWidth = 2);
          canvas.drawCircle(const Offset(16, 16), 2 + sin(turn * 4 * pi), dots);
          canvas.restore();
        }
      }
      return;
    }
    final points = _edgePoints(size, 3 + 3 * s, 2);
    final n = points.length;
    final stride = edge == FrameKind.stitch ? 6 : 32;
    final count = max(1, n ~/ stride);
    for (var i = 0; i < count; i++) {
      final index = (i * n / count).floor();
      final (a, normal) = points[index];
      final (b, _) = points[(index + stride ~/ 2) % n];
      if (edge == FrameKind.stitch) {
        canvas.drawLine(
          a,
          b,
          pen
            ..color = colors.last
            ..strokeCap = StrokeCap.round,
        );
      } else if (edge == FrameKind.circuit) {
        final tip = b + normal * (5 * s);
        canvas.drawLine(a, b, pen);
        canvas.drawLine(b, tip, pen);
        canvas.drawCircle(tip, 2 * s + .7, dots);
      } else {
        canvas.drawCircle(a, 1.2 * s + .6, dots);
      }
    }
    for (var i = 0; i < 3; i++) {
      final (p, _) = _along(points, (turn + i / 3) * n);
      _halo(canvas, p, 6 * s, colors.first);
      canvas.drawCircle(p, (edge == FrameKind.orbit ? 3 : 1.5) * s + .6, dots);
    }
  }

  void _drift(Canvas canvas, Size size) {
    final random = Random(82);
    final s = _scale(size);
    final paint = Paint()..strokeCap = StrokeCap.round;
    final count = (size.longestSide / 17).round().clamp(10, 32);
    Offset? last;
    for (var i = 0; i < count; i++) {
      final x = random.nextDouble(), y = random.nextDouble();
      final t = (time + y) % 1;
      final angle = 2 * pi * t;
      final p = Offset(size.width * x + 12 * s * sin(angle), (size.height + 32 * s) * (1 - t) - 16 * s);
      final r = (3 + 6 * random.nextDouble()) * s;
      final fade = sin(pi * t);
      switch (decor) {
        case CardDecor.meteors:
          if (i % 5 == 0) {
            final head = Offset((1.3 - t * 1.6) * size.width, (.05 + x * .45 + .5 * t) * size.height);
            final tail = head + Offset(size.width * .28, -size.height * .0875);
            final trail = Paint()
              ..strokeWidth = 2 * s
              ..shader = const LinearGradient(
                begin: Alignment.topRight,
                end: Alignment.bottomLeft,
                colors: [Color(0x001DCFFF), Color(0xFFCEFCFF)],
              ).createShader(Rect.fromPoints(head, tail));
            canvas.drawLine(tail, head, trail);
            canvas.drawCircle(head, 2 * s, paint..color = Colors.white);
            break;
          }
          canvas.drawCircle(Offset(x * size.width, y * size.height), 1.4 * s, paint..color = Colors.white.withValues(alpha: fade));
        case CardDecor.stars:
          final star = Offset(x * size.width, y * size.height + 4 * s * sin(angle));
          if (last != null && (star - last).distance < size.width * .55) {
            canvas.drawLine(
              last,
              star,
              paint
                ..color = const Color(0x557FBAFF)
                ..strokeWidth = s,
            );
          }
          last = star;
          final d = Offset(0, r * fade);
          paint
            ..color = const Color(0xFFE0EEFF)
            ..strokeWidth = s + .5;
          canvas.drawLine(star - d, star + d, paint);
          canvas.drawLine(star - Offset(d.dy * .6, 0), star + Offset(d.dy * .6, 0), paint);
        case CardDecor.fireflies:
          final at = p + Offset(16 * s * cos(3 * angle), 6 * s * sin(4 * angle));
          _halo(canvas, at, r, const Color(0xFFC6FF54).withValues(alpha: fade * fade));
          canvas.drawCircle(at, 1.8 * s, paint..color = const Color(0xFFFFFAC4).withValues(alpha: fade));
        case CardDecor.bubbles:
          canvas.drawCircle(
            p,
            r,
            Paint()
              ..style = PaintingStyle.stroke
              ..color = const Color(0xFF80E9FF).withValues(alpha: fade * .6),
          );
          canvas.drawCircle(p - Offset(r * .33, r * .42), r * .18, paint..color = Colors.white.withValues(alpha: fade * .8));
        case CardDecor.blossoms:
          canvas.save();
          canvas.translate(p.dx, size.height - p.dy);
          canvas.rotate(angle + x * pi);
          canvas.scale(r, r * (.4 + .6 * cos(angle).abs()));
          final petal = Path()
            ..moveTo(0, 1)
            ..quadraticBezierTo(-1.3, 0, -.2, -1)
            ..lineTo(0, -.64)
            ..lineTo(.24, -1)
            ..quadraticBezierTo(1.2, 0, 0, 1);
          canvas.drawPath(petal, paint..color = Color.lerp(const Color(0xFFFF8CBD), const Color(0xFFFFE6EE), x)!);
          canvas.restore();
        default:
          break;
      }
    }
  }

  void _horizon(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final phase = time * 2 * pi;
    if (decor == CardDecor.borealis) {
      for (var i = 0; i < 3; i++) {
        final ribbon = Path()..moveTo(0, 0);
        for (var j = 0; j <= 32; j++) {
          final x = j / 32;
          ribbon.lineTo(w * x, h * (.29 + .09 * i + .12 * sin(x * 6 + phase + i) + .04 * cos(x * 13 - phase)));
        }
        ribbon.lineTo(w, 0);
        final tint = const [Color(0x6641FFBD), Color(0x5529CDFF), Color(0x558776FF)][i];
        canvas.drawPath(
          ribbon,
          Paint()
            ..shader = LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [tint.withValues(alpha: 0), tint],
            ).createShader(ribbon.getBounds()),
        );
      }
      return;
    }
    final grid = decor == CardDecor.synth;
    final moon = Offset(w * .77, h * .74 + 3 * sin(phase));
    final r = size.shortestSide * .095;
    _halo(canvas, moon, r * 1.4, grid ? const Color(0x88FE4DC8) : const Color(0x665B88FB));
    canvas.drawCircle(
      moon,
      r,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: grid ? const [Color(0xFFFFBB54), Color(0xFFFF368B)] : const [Color(0xFFFFFCE1), Color(0xFF91B6FD)],
        ).createShader(Rect.fromCircle(center: moon, radius: r)),
    );
    if (grid) {
      final line = Paint()
        ..color = const Color(0x998867FF)
        ..strokeWidth = 1;
      for (var x = -6; x <= 6; x++) {
        canvas.drawLine(Offset(w * (.5 + x * .085), h * .81), Offset(w * (.5 + x * .26), h), line);
      }
      for (var j = 0; j < 6; j++) {
        final t = (j + (time * 3) % 1) / 6;
        final y = h * (.81 + .19 * t * t);
        canvas.drawLine(Offset(0, y), Offset(w, y), line);
      }
    } else {
      final random = Random(16);
      for (var i = 0; i < 3; i++) {
        final ridge = Path()..moveTo(0, h);
        for (var j = -1; j <= 13; j++) {
          ridge.lineTo(w * (j / 12 + .015 * sin(phase + i)), h * (.84 + .065 * i - .14 * random.nextDouble()));
        }
        ridge.lineTo(w, h);
        canvas.drawPath(ridge, Paint()..color = const [Color(0xAD6975BB), Color(0xD1374174), Color(0xF0172043)][i]);
      }
    }
  }

  static final _flakes = _snowSeeds();

  static List<(double, double, double, int, double)> _snowSeeds() {
    final random = Random(7);
    return List.generate(90, (_) => (
      random.nextDouble(), random.nextDouble(), random.nextDouble(), 1 + random.nextInt(2), 1 + random.nextDouble() * 1.8,
    ));
  }

  /// Flakes falling, each swaying a little; they come round again where they started, so the loop doesn't jump. Soft
  /// round dots moved smoothly on every tick (the original snow: the hand-drawn, stepped flakes looked laggy).
  void _snow(Canvas canvas, Size size) {
    final scale = (size.width / 360).clamp(.65, 1.4).toDouble();
    final count = (size.width * size.height / 2600).clamp(14, _flakes.length).round();
    final paint = Paint();
    for (var i = 0; i < count; i++) {
      final (x0, y0, phase, speed, radius) = _flakes[i];
      final r = radius * scale;
      final y = ((y0 + time * speed) % 1) * (size.height + 10) - 5;
      final x = x0 * size.width + sin((time * speed + phase) * 2 * pi) * 6 * scale;
      paint.color = Colors.white.withValues(alpha: .35 + .35 * (r / (2.8 * scale)));
      canvas.drawCircle(Offset(x, y), r, paint);
    }
  }

  static const _inkColor = Color(0xFF16101E);
  Paint _inkLine(double width, [double alpha = .85]) => Paint()
    ..color = _inkColor.withValues(alpha: alpha)
    ..style = PaintingStyle.stroke
    ..strokeWidth = width
    ..strokeJoin = StrokeJoin.round
    ..strokeCap = StrokeCap.round;

  double _scale(Size size) => (size.width / 360).clamp(.3, 1.4).toDouble();

  /// A soft glow in [color] to fill a circle of twice [radius] round [c] with: what a disc of [radius], blurred by
  /// half of it, looks like, but as a gradient, so there's no blur to work out for each of a fire's fifty-odd flames
  /// on every frame.
  static Shader _softDisc(Offset c, double radius, Color color) => RadialGradient(
    colors: [for (final a in const [.86, .78, .5, .18, .0]) color.withValues(alpha: color.a * a)],
    stops: const [0, .25, .5, .75, 1],
  ).createShader(Rect.fromCircle(center: c, radius: radius * 2));

  static void _halo(Canvas canvas, Offset at, double r, Color color) {
    canvas.drawCircle(at, 2 * r, Paint()..shader = _softDisc(at, r, color));
  }

  /// Staggered bolts grow and fade, with a stable fork pattern for each strike.
  void _lightning(Canvas canvas, Size size) {
    final s = _scale(size);
    for (var i = 0; i < 3; i++) {
      final cycle = time * 12 + i / 3;
      final t = cycle % 1;
      final random = Random((cycle.floor() % 12) * 23 + i);
      final alpha = sin(pi * t);
      final start = Offset(random.nextDouble() * size.width, random.nextDouble() * size.height);
      final path = Path()..moveTo(start.dx, start.dy);
      final d = start.dx < size.width / 2 ? 1 : -1;
      var at = start;
      for (var j = 0; j < 20; j++) {
        final reach = (t * 42 - j).clamp(0.0, 1.0);
        if (reach == 0) break;
        at += Offset(d * (.3 + random.nextDouble()) * size.width / 30,
            (random.nextDouble() - .5) * 30 * s + 3 * s * sin(t * 11 + j)) * reach;
        path.lineTo(at.dx, at.dy);
        if (j % 6 == 3) {
          path.relativeLineTo(-d * s * 3 * reach, 8 * s * reach);
          path.relativeLineTo(d * s * 12 * reach, 10 * s * reach);
          path.moveTo(at.dx, at.dy);
        }
      }
      final pen = Paint()..style = PaintingStyle.stroke..strokeJoin = StrokeJoin.round;
      for (final (width, color) in const [(8, Color(0x484563FF)), (3, Color(0xCF8398FF)), (1, Color(0xFFFFFFFF))]) {
        canvas.drawPath(path, pen..strokeWidth = width * s..color = color.withValues(alpha: alpha * color.a));
      }
      _halo(canvas, at, 6 * s, const Color(0xFF95BAFF).withValues(alpha: alpha));
    }
  }

  /// A glowing purple orb of energy low on the card: it pulses, light streaks spiral into it, a ring pulses out
  /// now and then, and specks drift through a violet haze.
  void _voidOrb(Canvas canvas, Size size) {
    final scale = _scale(size);
    final center = Offset(size.width * .5, size.height * .64);
    final pulse = .5 + .5 * sin(time * 6 * 2 * pi); // 6 beats a loop
    final radius = (32 + 5 * pulse) * scale;
    // The haze.
    final haze = Rect.fromCircle(center: center, radius: size.longestSide * .75);
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = RadialGradient(
          colors: [
            const Color(0xFF9B2CFF).withValues(alpha: .6),
            const Color(0xFF5A10B0).withValues(alpha: .3),
            const Color(0x002A0650),
          ],
          stops: const [0, .35, 1],
        ).createShader(haze),
    );
    final random = Random(21);
    // Specks drifting sideways, flickering.
    final specks = (size.width * size.height / 4000).clamp(8, 50).round();
    for (var i = 0; i < specks; i++) {
      final x0 = random.nextDouble(), y0 = random.nextDouble(), phase = random.nextDouble();
      final speed = 1 + random.nextInt(2);
      final x = ((x0 + time * speed * (random.nextBool() ? 1 : -1)) % 1) * size.width;
      final y = y0 * size.height + sin((time * speed + phase) * 2 * pi) * 8 * scale;
      final alpha = .25 + .45 * (.5 + .5 * sin((time * 8 + phase) * 2 * pi));
      canvas.drawCircle(Offset(x, y), (.8 + random.nextDouble()) * scale, Paint()..color = const Color(0xFFE2B8FF).withValues(alpha: alpha));
    }
    // Streaks spiralling in.
    final streaks = 26;
    for (var i = 0; i < streaks; i++) {
      final angle0 = random.nextDouble() * 2 * pi, phase = random.nextDouble();
      final reach = (70 + random.nextDouble() * 110) * scale;
      final p = (time * 3 + phase) % 1; // 0 far out, 1 at the orb
      final dist = radius * .8 + (1 - p) * reach;
      final angle = angle0 + p * 2.4;
      final head = center + Offset(cos(angle), sin(angle)) * dist;
      final tailDist = dist + 16 * scale * (1 - p * .5);
      final tail = center + Offset(cos(angle - .25), sin(angle - .25)) * tailDist;
      final alpha = sin(p * pi);
      canvas.drawLine(
        tail,
        head,
        Paint()
          ..color = const Color(0xFFD9A6FF).withValues(alpha: .8 * alpha)
          ..strokeWidth = 1.6 * scale
          ..strokeCap = StrokeCap.round,
      );
    }
    // A ring pulsing out, twice a loop.
    // (No blurs in this effect: it's drawn on every display tick, and its big blurs made scrolling past it lag. A soft
    // edge is a wider, fainter stroke under the line, and the glows are gradients.)
    final ring = (time * 2) % 1;
    final ringRadius = radius + ring * 90 * scale;
    final ringWidth = 2.5 * scale * (1 - ring) + .5;
    final ringColor = const Color(0xFFC77DFF).withValues(alpha: .5 * (1 - ring));
    final ringPaint = Paint()..style = PaintingStyle.stroke;
    canvas.drawCircle(center, ringRadius, ringPaint..color = ringColor.withValues(alpha: ringColor.a * .35)..strokeWidth = ringWidth + 4 * scale);
    canvas.drawCircle(center, ringRadius, ringPaint..color = ringColor..strokeWidth = ringWidth);
    // The orb: a wide glow, a violet body and a bright, nearly white core.
    final glow = radius * 1.75;
    canvas.drawCircle(center, glow * 2, Paint()..shader = _softDisc(center, glow, const Color(0xFF9B30FF).withValues(alpha: .45 + .15 * pulse)));
    final body = radius * 1.06;
    canvas.drawCircle(
      center,
      body,
      Paint()
        ..shader = RadialGradient(
          colors: const [Color(0xFFFBF2FF), Color(0xFFD08CFF), Color(0xFF8A2BE2), Color(0x008A2BE2)],
          stops: const [0, .42, .9, 1],
        ).createShader(Rect.fromCircle(center: center, radius: body)),
    );
  }

  // Every blob uses the same angles and upward stretch, even as its outline ripples.
  static final _blazeRing = List.generate(23, (j) {
    final a = j / 22 * 2 * pi, y = sin(a);
    return (a, cos(a), y, y < 0 ? 1 + .9 * pow(-y, 3) : 1.0);
  });

  /// A blazing anime fire: hard-edged, flat-coloured flames in layers (crimson and magenta outside, then orange,
  /// yellow and a white-hot core) that boil upwards like hand-drawn animation. Heaviest
  /// along the sides and bottom so the middle (the card's text) stays readable, with glowing out-of-focus dots and
  /// sparks.
  void _blaze(Canvas canvas, Size size) {
    final scale = _scale(size);
    final rect = Offset.zero & size;
    final t = time;
    // A dark red glow rising from the bottom.
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [const Color(0xFFE02A1E).withValues(alpha: .5), const Color(0xFF9C1A6A).withValues(alpha: .2), const Color(0x00600A40)],
          stops: const [0, .5, 1],
        ).createShader(rect),
    );
    const crimson = Color(0xFFD81E3A), magenta = Color(0xFFD02BD6), orange = Color(0xFFFF7A1A);
    const yellow = Color(0xFFFFD43A), white = Color(0xFFFFF8E6);
    final random = Random(17);
    // Soft glowing dots, out of focus, drifting up.
    for (var i = 0; i < 9; i++) {
      final x0 = random.nextDouble(), phase = random.nextDouble();
      final p = (time + phase) % 1;
      final at = Offset(x0 * size.width + sin((p + phase) * 2 * pi) * 12 * scale, size.height * (1.05 - p * 1.1));
      final r = (5 + random.nextDouble() * 7) * scale;
      canvas.drawCircle(at, r * 2, Paint()..shader = _softDisc(at, r, (random.nextBool() ? orange : yellow).withValues(alpha: .45 * sin(p * pi))));
    }
    // One flame shape: a lumpy blob, pulled up into a point, its outline rippling from frame to frame.
    Path blob(Offset c, double rx, double ry, double seed) {
      final path = Path();
      for (var j = 0; j < _blazeRing.length; j++) {
        final (a, dx, dy, up) = _blazeRing[j];
        final ripple = 1 + .22 * sin(3 * a + seed * 7 + t * 2 * pi * 3) + .14 * sin(5 * a - seed * 11 + t * 2 * pi * 4);
        final x = c.dx + dx * rx * ripple, y = c.dy + dy * ry * ripple * up;
        j == 0 ? path.moveTo(x, y) : path.lineTo(x, y);
      }
      return path..close();
    }

    final columns = (size.width / (40 * scale)).ceil().clamp(5, 20);
    final glow = Paint()..blendMode = BlendMode.plus;
    final flames = <(Offset, double, double, double, double)>[]; // centre, width, height, seed, how high (0-1)
    for (var c = 0; c < columns; c++) {
      final x0 = (c + .5) / columns + (random.nextDouble() - .5) * .6 / columns;
      final edge = (x0 - .5).abs() * 2; // 0 in the middle, 1 at the sides
      final tall = size.height * (.2 + .85 * pow(edge, 1.6)) * (.85 + random.nextDouble() * .3);
      final speed = 2 + random.nextInt(2), phase = random.nextDouble();
      final width = (28 + random.nextDouble() * 18) * scale * (.8 + .4 * edge);
      const blobs = 6;
      for (var k = 0; k < blobs; k++) {
        final h = (k / blobs + t * speed + phase) % 1; // 0 at the bottom, 1 at the top
        final y = size.height + 8 * scale - h * tall;
        final x = x0 * size.width + sin((h * 1.4 + phase + t * speed) * 2 * pi) * 14 * scale;
        final grow = h < .12 ? h / .12 : 1 - (h - .12) / .88 * .85; // swells, then shrinks away as it rises
        flames.add((Offset(x, y), width * grow, width * 1.15 * grow, c * 13.0 + k, h));
      }
    }
    // A soft glow under all the flames.
    for (final (c, w, _, _, h) in flames) {
      // Not the ones just starting at the bottom: they're behind the others, where the glow is already full.
      if (w < 1 || h < .15) continue;
      glow.shader = _softDisc(c, w * 1.35, Color.lerp(orange, magenta, h)!.withValues(alpha: .27));
      canvas.drawCircle(c, w * 2.7, glow);
    }
    // Then each layer over all the flames, so the colours band like cel shading: outer, orange, yellow, white core.
    final fill = Paint();
    for (final (layer, shrink, lift) in const [(0, 1.0, 0.0), (1, .74, .1), (2, .5, .18), (3, .27, .24)]) {
      for (final (c, w, hgt, seed, h) in flames) {
        if (w < 1) continue;
        final color = switch (layer) {
          0 => Color.lerp(crimson, magenta, (h * 1.3).clamp(0, 1))!,
          1 => Color.lerp(orange, const Color(0xFFFF4FA0), (h * 1.2).clamp(0, 1))!,
          2 => yellow,
          _ => white,
        };
        // The inner layers sit lower in the flame, where it's hottest, and fade out higher up.
        if (layer >= 2 && h > (layer == 2 ? .75 : .5)) continue;
        canvas.drawPath(blob(c + Offset(0, hgt * lift), w * shrink, hgt * shrink, seed + layer), fill..color = color);
      }
    }
    // Sparks: small hard bits flung up.
    final sparks = Random(3);
    for (var i = 0; i < 18; i++) {
      final x = sparks.nextDouble() * size.width;
      final edge = (x / size.width - .5).abs() * 2;
      final life = (sparks.nextDouble() + time * 3) % 1;
      final y = size.height * (1 - life * (.3 + .6 * edge));
      final r = (1 + sparks.nextDouble() * 1.6) * scale;
      canvas.drawRect(
        Rect.fromCenter(center: Offset(x, y), width: r * 1.4, height: r * 2.4),
        Paint()..color = (sparks.nextBool() ? const Color(0xFFFF9A3A) : const Color(0xFFFF5AC8)).withValues(alpha: .9 * sin(life * pi)),
      );
    }
  }

  static const _dragonPoints = 70;
  static final _taper = List.generate(_dragonPoints + 1, (i) {
    final t = i / _dragonPoints;
    return t < .06 ? .75 + t / .06 * .25 : pow(1 - (t - .06) / .94, .8).toDouble();
  });

  /// A long eastern dragon of water, fire or lightning, winding round the card in a figure of eight: a glowing
  /// body that tapers to the tail with fins along its back, a head with horns, whiskers and bright eyes, and spray,
  /// embers or crackles trailing it.
  void _dragon(Canvas canvas, Size size, _DragonKind kind) {
    final scale = _scale(size);
    final original = tint == null || tint == CardTint.blue || tint == CardTint.orange || tint == CardTint.purple;
    final (glowColor, bodyColor, coreColor, eyeColor) = !original
        ? (_accent, Color.lerp(_accent, Colors.white, .3)!, Color.lerp(_accent, Colors.white, .88)!, Colors.white)
        : switch (kind) {
      _DragonKind.water => (const Color(0xFF1E8CFF), const Color(0xFF63CCFF), const Color(0xFFF0FBFF), const Color(0xFF3CFFB4)),
      _DragonKind.fire => (const Color(0xFFFF4A00), const Color(0xFFFF9A2A), const Color(0xFFFFF2B8), const Color(0xFFFFF04A)),
      _DragonKind.lightning => (const Color(0xFF7A62FF), const Color(0xFFB8AAFF), const Color(0xFFFFFFFF), const Color(0xFFFFFFFF)),
    };
    // The path it swims: a figure of eight over the card, once round per loop.
    // A small, quicker wave on top makes it slither.
    Offset along(double u) => Offset(
          size.width * (.5 + .38 * sin(2 * pi * u)) + sin(2 * pi * u * 9) * 7 * scale,
          size.height * (.52 + .32 * sin(4 * pi * u + .6)) + cos(2 * pi * u * 9) * 7 * scale,
        );
    const points = _dragonPoints, length = .42; // how much of the path the body covers
    final spine = [for (var i = 0; i <= points; i++) along(time - i / points * length)];
    final widest = 17 * scale;
    double widthAt(int i) => widest * _taper[i] + .6 * scale;
    final normals = <Offset>[];
    for (var i = 0; i <= points; i++) {
      final d = spine[min(i + 1, points)] - spine[max(i - 1, 0)];
      final distance = d.distance;
      final n = distance == 0 ? const Offset(0, 1) : Offset(d.dy, -d.dx) / distance;
      normals.add(n);
    }
    final body = Path()..moveTo(spine[0].dx + normals[0].dx * widthAt(0), spine[0].dy + normals[0].dy * widthAt(0));
    for (var i = 1; i <= points; i++) {
      final w = widthAt(i);
      body.lineTo(spine[i].dx + normals[i].dx * w, spine[i].dy + normals[i].dy * w);
    }
    for (var i = points; i >= 0; i--) {
      final w = widthAt(i);
      body.lineTo(spine[i].dx - normals[i].dx * w, spine[i].dy - normals[i].dy * w);
    }
    body.close();
    // Glow, then the body, then fins, then a bright line down the middle and streaks along the sides.
    canvas.drawPath(
      body,
      Paint()
        ..color = glowColor.withValues(alpha: .7)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, 12 * scale),
    );
    final fins = Path();
    for (var i = 6; i < points - 6; i += 5) {
      final w = widthAt(i);
      final back = spine[i] + normals[i] * w;
      final tip = spine[i + 2] + normals[i + 2] * (w + 7 * scale * (1 - i / points));
      final next = spine[i + 4] + normals[i + 4] * widthAt(i + 4);
      fins
        ..moveTo(back.dx, back.dy)
        ..lineTo(tip.dx, tip.dy)
        ..lineTo(next.dx, next.dy)
        ..close();
    }
    canvas.drawPath(fins, Paint()..color = bodyColor.withValues(alpha: .85));
    canvas.drawPath(body, Paint()..color = bodyColor.withValues(alpha: .9));
    final spineLine = Path()..moveTo(spine[0].dx, spine[0].dy);
    for (var i = 1; i <= points * .9; i++) {
      spineLine.lineTo(spine[i].dx, spine[i].dy);
    }
    canvas.drawPath(
      spineLine,
      Paint()
        ..color = coreColor.withValues(alpha: .9)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4 * scale
        ..strokeCap = StrokeCap.round
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, 1.2 * scale),
    );
    final streak = Paint()
      ..color = coreColor.withValues(alpha: .6)
      ..strokeWidth = 1.1 * scale
      ..strokeCap = StrokeCap.round;
    for (var i = 4; i < points - 4; i += 3) {
      final w = widthAt(i) * .55 * (i.isEven ? 1 : -1);
      canvas.drawLine(spine[i] + normals[i] * w, spine[i + 2] + normals[i + 2] * w * .7, streak);
    }
    // The head in side view, drawn pointing along +x, turned to face the way it swims and kept upright (flipped
    // when it swims leftwards).
    final head = spine[0];
    final ahead = along(time + .004) - head;
    final angle = atan2(ahead.dy, ahead.dx);
    final flip = cos(angle) < 0;
    // The belly side, for the legs (the same side as the head's lower jaw).
    final belly = flip ? -1.0 : 1.0;
    final fill = Paint()..color = bodyColor;
    final edge = Paint()
      ..color = coreColor.withValues(alpha: .85)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.1 * scale
      ..strokeJoin = StrokeJoin.miter
      ..strokeCap = StrokeCap.round;
    // Legs: two pairs, each bent, with three claws.
    for (final i in [12, 34]) {
      final w = widthAt(i);
      final n = normals[i] * belly;
      final back = (spine[i + 1] - spine[i - 1]);
      final along1 = back.distance == 0 ? const Offset(1, 0) : back / back.distance; // towards the tail
      for (final (offset, reach) in [(-2.0, 1.0), (2.0, .85)]) {
        final hip = spine[i] + n * w * .6 + along1 * offset * scale;
        final knee = hip + n * 16 * scale * reach + along1 * 8 * scale;
        final foot = knee + n * 8 * scale - along1 * 10 * scale;
        canvas.drawPath(
          Path()
            ..moveTo(hip.dx, hip.dy)
            ..lineTo(knee.dx, knee.dy)
            ..lineTo(foot.dx, foot.dy),
          Paint()
            ..color = bodyColor
            ..style = PaintingStyle.stroke
            ..strokeWidth = 4.6 * scale * reach
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round,
        );
        for (var c = -1; c <= 1; c++) {
          final dir = Offset.fromDirection((-along1).direction + c * .5, 1);
          canvas.drawLine(foot, foot + dir * 6 * scale + n * 2 * scale, edge..strokeWidth = 1.6 * scale);
        }
      }
    }
    canvas.save();
    canvas.translate(head.dx, head.dy);
    canvas.rotate(angle);
    canvas.scale(scale * 1.7, scale * 1.7 * (flip ? -1 : 1));
    final open = 4 + 3 * sin(time * 4 * 2 * pi); // the jaw opening and closing a little
    final wave = sin(time * 8 * 2 * pi);
    final glowPaint = Paint()..color = glowColor.withValues(alpha: .8)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8);
    // Mane: flame-like spikes behind the head, above and below the neck.
    final mane = Path();
    for (var k = 0; k < 6; k++) {
      final x = -6.0 - k * 5;
      mane
        ..moveTo(x + 4, -6)
        ..lineTo(x - 10 - k * 1.5, -16 - (k.isEven ? 6 : 0) + wave * 1.5)
        ..lineTo(x - 2, -6)
        ..moveTo(x + 4, 6)
        ..lineTo(x - 8 - k * 1.5, 13 + (k.isEven ? 4 : 0) - wave * 1.5)
        ..lineTo(x - 2, 6);
    }
    canvas.drawPath(mane, glowPaint);
    canvas.drawPath(mane, Paint()..color = coreColor.withValues(alpha: .85));
    // Antlers: sweeping back with two tines each.
    final antler = Paint()
      ..color = coreColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round;
    for (final (dx, lift) in [(0.0, 0.0), (5.0, 3.0)]) {
      canvas.drawPath(
        Path()
          ..moveTo(-2 + dx, -11)
          ..quadraticBezierTo(-12 + dx, -26 - lift, -30 + dx, -28 - lift)
          ..moveTo(-10 + dx, -20 - lift * .5)
          ..lineTo(-8 + dx, -30 - lift)
          ..moveTo(-20 + dx, -25 - lift)
          ..lineTo(-20 + dx, -34 - lift),
        antler..strokeWidth = dx == 0 ? 2.2 : 1.5,
      );
    }
    // Upper jaw and skull: a long snout with a ridge over the eye.
    final upper = Path()
      ..moveTo(-10, -9)
      ..lineTo(-2, -13)
      ..lineTo(6, -14) // brow
      ..lineTo(10, -9)
      ..lineTo(24, -7)
      ..lineTo(34, -5)
      ..lineTo(39, -2) // nose
      ..lineTo(37, 1)
      ..lineTo(22, 1)
      ..lineTo(6, 3)
      ..lineTo(-8, 6)
      ..close();
    // Lower jaw, hinged near the back of the mouth.
    final lower = Path()
      ..moveTo(4, 4)
      ..lineTo(33, 3 + open)
      ..lineTo(31, 6 + open)
      ..lineTo(18, 9 + open * .6)
      ..lineTo(2, 11)
      ..lineTo(-6, 8)
      ..close();
    canvas.drawPath(upper, glowPaint);
    canvas.drawPath(lower, glowPaint);
    // The inside of the mouth, dark, between the jaws.
    canvas.drawPath(
      Path()
        ..moveTo(4, 2)
        ..lineTo(36, 1)
        ..lineTo(33, 3 + open)
        ..close(),
      Paint()..color = const Color(0xFF14060A),
    );
    // Fangs and teeth.
    final teeth = Path();
    for (final x in [32.0, 26.0, 20.0, 14.0]) {
      final long = x == 32 || x == 20;
      teeth
        ..moveTo(x, 1)
        ..lineTo(x - 1.2, 1 + (long ? 4.5 : 2.5))
        ..lineTo(x - 2.4, 1)
        ..moveTo(x - 2, 3 + open * (x - 4) / 29)
        ..lineTo(x - 3.2, 3 + open * (x - 4) / 29 - (long ? 3.5 : 2))
        ..lineTo(x - 4.4, 3 + open * (x - 4) / 29);
    }
    canvas.drawPath(teeth, Paint()..color = Colors.white);
    canvas.drawPath(lower, fill);
    canvas.drawPath(lower, edge..strokeWidth = 1.1);
    canvas.drawPath(upper, fill);
    canvas.drawPath(upper, edge);
    // The ridge over the eye and a nostril.
    canvas.drawPath(
      Path()
        ..moveTo(-2, -11)
        ..lineTo(4, -15)
        ..lineTo(7, -11)
        ..lineTo(12, -13)
        ..lineTo(14, -9),
      edge..strokeWidth = 1.4,
    );
    canvas.drawCircle(const Offset(35, -3), .9, Paint()..color = const Color(0xFF14060A));
    // A slanted eye.
    final eye = Path()
      ..moveTo(3, -7)
      ..quadraticBezierTo(8, -11, 13, -8)
      ..quadraticBezierTo(8, -5.5, 3, -7)
      ..close();
    canvas.drawPath(eye, Paint()..color = eyeColor.withValues(alpha: .8)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3));
    canvas.drawPath(eye, Paint()..color = eyeColor);
    canvas.drawLine(const Offset(8.5, -9.5), const Offset(8, -6.2), Paint()..color = const Color(0xFF14060A)..strokeWidth = 1);
    // A spiky beard under the jaw.
    final beard = Path();
    for (var k = 0; k < 4; k++) {
      final x = 14.0 - k * 5;
      beard
        ..moveTo(x, 9 + open * .4)
        ..lineTo(x - 7, 17 + k * 1.5 + open * .4 - wave)
        ..lineTo(x - 3, 9 + open * .3);
    }
    canvas.drawPath(beard, Paint()..color = coreColor.withValues(alpha: .85));
    // Long barbels from the nose, flowing back along the body.
    final barbel = Paint()
      ..color = coreColor.withValues(alpha: .85)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..strokeCap = StrokeCap.round;
    canvas.drawPath(
      Path()
        ..moveTo(34, -3)
        ..cubicTo(26, -18, 6, -20 + 4 * wave, -26, -12 - 5 * wave)
        ..moveTo(33, 0)
        ..cubicTo(28, 14 + open, 4, 18 - 4 * wave, -30, 16 + 6 * wave),
      barbel,
    );
    canvas.restore();
    // What it trails.
    final random = Random(23);
    switch (kind) {
      case _DragonKind.water:
        // Spray: streaks and drops flung off the body.
        for (var i = 0; i < 26; i++) {
          final at = random.nextDouble(), phase = random.nextDouble();
          final p = (time * 4 + phase) % 1;
          final idx = (at * points * .9).round();
          final side = random.nextBool() ? 1.0 : -1.0;
          final from = spine[idx] + normals[idx] * side * (widthAt(idx) + p * 26 * scale);
          final dir = normals[idx] * side;
          canvas.drawLine(
            from,
            from + dir * 6 * scale + Offset(-dir.dy, dir.dx) * 3 * scale,
            Paint()
              ..color = coreColor.withValues(alpha: .7 * (1 - p))
              ..strokeWidth = 1.4 * scale
              ..strokeCap = StrokeCap.round,
          );
        }
      case _DragonKind.fire:
        // Embers drifting up off the body.
        for (var i = 0; i < 30; i++) {
          final at = random.nextDouble(), phase = random.nextDouble();
          final p = (time * 3 + phase) % 1;
          final idx = (at * points).round().clamp(0, points);
          final from = spine[idx] + Offset((random.nextDouble() - .5) * 20 * scale, -p * 50 * scale);
          _halo(canvas, from, 1.6 * scale, (random.nextBool() ? coreColor : glowColor).withValues(alpha: 1 - p));
        }
      case _DragonKind.lightning:
        // The forks flex as the dragon turns.
        final r = Random(37);
        final crackle = Path();
        for (var i = 0; i < 4; i++) {
          final idx = r.nextInt(points);
          var at = spine[idx];
          final out = normals[idx] * (r.nextBool() ? 1 : -1);
          crackle.moveTo(at.dx, at.dy);
          for (var k = 0; k < 5; k++) {
            at += out * (6 + r.nextDouble() * 6) * scale + Offset(-out.dy, out.dx) * ((r.nextDouble() - .5) * 14 + 4 * sin(36 * pi * time + i + k)) * scale;
            crackle.lineTo(at.dx, at.dy);
          }
        }
        canvas.drawPath(
          crackle,
          Paint()
            ..color = glowColor
            ..style = PaintingStyle.stroke
            ..strokeWidth = 4 * scale
            ..maskFilter = MaskFilter.blur(BlurStyle.normal, 3 * scale),
        );
        canvas.drawPath(
          crackle,
          Paint()
            ..color = Colors.white
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1 * scale,
        );
    }
  }

  /// Glowing petals of light in one colour, drifting and turning in a soft haze, with big out-of-focus lights.
  void _glowPetals(Canvas canvas, Size size, Color color) {
    final scale = _scale(size);
    final light = Color.lerp(color, Colors.white, .65)!;
    final random = Random(31);
    // The haze: two big soft patches drifting slowly.
    for (var i = 0; i < 2; i++) {
      final c = Offset(
        size.width * (.3 + .4 * i + .12 * sin((time + i * .5) * 2 * pi)),
        size.height * (.45 + .25 * i + .08 * cos((time + i * .3) * 2 * pi)),
      );
      final r = size.shortestSide * .55;
      canvas.drawCircle(
        c,
        r,
        Paint()
          ..shader = RadialGradient(colors: [color.withValues(alpha: .28), color.withValues(alpha: 0)])
              .createShader(Rect.fromCircle(center: c, radius: r)),
      );
    }
    // Out-of-focus lights.
    for (var i = 0; i < 8; i++) {
      final x0 = random.nextDouble(), y0 = random.nextDouble(), phase = random.nextDouble();
      final c = Offset(x0 * size.width + sin((time + phase) * 2 * pi) * 10 * scale, y0 * size.height);
      final r = (8 + random.nextDouble() * 12) * scale;
      _halo(canvas, c, r, color.withValues(alpha: .14 + .1 * sin((time * 2 + phase) * 2 * pi)));
    }
    // Petals: pointed at both ends, turning as they drift up and sideways, flickering a little.
    final count = (size.width * size.height / 3500).clamp(10, 50).round();
    for (var i = 0; i < count; i++) {
      final x0 = random.nextDouble(), y0 = random.nextDouble(), phase = random.nextDouble();
      final speed = 1 + random.nextInt(2);
      final y = (1 - ((y0 + time * speed) % 1)) * (size.height + 20) - 10;
      final x = x0 * size.width + sin((time * speed + phase) * 2 * pi) * 18 * scale;
      final len = (5 + random.nextDouble() * 7) * scale;
      final turn = phase * 2 * pi + time * 2 * pi * (random.nextBool() ? 1 : -1);
      final squash = .35 + .3 * cos(turn * 2).abs(); // seen edge-on now and then
      final alpha = .55 + .45 * sin((time * 6 + phase) * 2 * pi).abs();
      canvas.save();
      canvas.translate(x, y);
      canvas.rotate(turn);
      final petal = Path()
        ..moveTo(-len, 0)
        ..quadraticBezierTo(0, -len * squash, len, 0)
        ..quadraticBezierTo(0, len * squash, -len, 0)
        ..close();
      _halo(canvas, Offset.zero, len * .72, color.withValues(alpha: .55 * alpha));
      canvas.drawPath(petal, Paint()..color = light.withValues(alpha: alpha));
      canvas.restore();
    }
  }

  /// Rain on a grey day, anime style: the card washed grey, dark clouds drifting over the top, thin streaks of rain
  /// near and far, and ripples where it lands.
  void _sadRain(Canvas canvas, Size size) {
    final scale = _scale(size);
    final rect = Offset.zero & size;
    canvas.drawRect(rect, Paint()..color = const Color(0xFF7E848C).withValues(alpha: .2));
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0x66202226), Color(0x00202226), Color(0x33101114)],
        ).createShader(rect),
    );
    final random = Random(41);
    // Clouds.
    for (var i = 0; i < 7; i++) {
      final x0 = random.nextDouble(), y0 = random.nextDouble();
      final x = (((x0 + time) % 1) * 1.8 - .4) * size.width;
      final y = size.height * (.02 + y0 * .22);
      final w = (90 + random.nextDouble() * 80) * scale;
      canvas.save();
      canvas.translate(x, y);
      canvas.scale(1, .48);
      final grey = Color.lerp(const Color(0xFF202839), const Color(0xFF687C99), random.nextDouble())!;
      _halo(canvas, Offset.zero, w * .44, grey.withValues(alpha: .46));
      canvas.restore();
    }
    // Rain: far (faint, short) and near (longer, brighter).
    for (final (count, len, width, alpha, speeds) in [(70, 14.0, .8, .22, 5), (30, 34.0, 1.2, .38, 3)]) {
      final paint = Paint()
        ..color = const Color(0xFFDDE2E8).withValues(alpha: alpha)
        ..strokeWidth = width * scale
        ..strokeCap = StrokeCap.round;
      final n = (count * size.width / 360).round().clamp(10, count * 2);
      for (var i = 0; i < n; i++) {
        final x0 = random.nextDouble(), y0 = random.nextDouble();
        final speed = speeds + random.nextInt(2);
        final l = len * scale * (.7 + random.nextDouble() * .6);
        final y = ((y0 + time * speed) % 1) * (size.height + l * 2) - l;
        final x = x0 * size.width - y / size.height * 6 * scale;
        canvas.drawLine(Offset(x, y), Offset(x - 1.5 * scale, y + l), paint);
      }
    }
    // Ripples along the bottom.
    for (var i = 0; i < 8; i++) {
      final x0 = random.nextDouble(), phase = random.nextDouble();
      final p = (time * 4 + phase) % 1;
      final c = Offset(x0 * size.width, size.height * (.9 + random.nextDouble() * .08));
      canvas.drawOval(
        Rect.fromCenter(center: c, width: (4 + 22 * p) * scale, height: (1.5 + 6 * p) * scale),
        Paint()
          ..color = const Color(0xFFDDE2E8).withValues(alpha: .4 * (1 - p))
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1 * scale,
      );
    }
  }

  /// Black flames, anime style: tattered black flames rising up the sides of the card against a bright haze of
  /// [haze] (white for the classic look), flickering frame by frame, with flakes of black ash.
  void _darkFlames(Canvas canvas, Size size, Color haze) {
    final scale = _scale(size);
    final t = time;
    // The bright haze behind them, strongest at the sides and bottom.
    for (final side in [0.0, 1.0]) {
      final c = Offset(size.width * side, size.height * .65);
      final r = size.longestSide * .6;
      canvas.drawCircle(
        c,
        r,
        Paint()
          ..shader = RadialGradient(colors: [haze.withValues(alpha: .7), haze.withValues(alpha: .25), haze.withValues(alpha: 0)], stops: const [0, .5, 1])
              .createShader(Rect.fromCircle(center: c, radius: r)),
      );
    }
    final floor = Rect.fromLTRB(0, size.height * .7, size.width, size.height);
    canvas.drawRect(
      floor,
      Paint()
        ..shader = LinearGradient(begin: Alignment.bottomCenter, end: Alignment.topCenter, colors: [haze.withValues(alpha: .5), haze.withValues(alpha: 0)])
            .createShader(floor),
    );
    // A tattered flame: a lumpy blob with a ragged edge, drawn out upwards into a point.
    Path wisp(Offset c, double rx, double ry, double seed) {
      final path = Path();
      const steps = 30;
      for (var j = 0; j <= steps; j++) {
        final a = j / steps * 2 * pi;
        final ripple = 1 + .3 * sin(2 * a + seed * 7 + t * 2 * pi * 3) + .18 * sin(5 * a - seed * 5 + t * 2 * pi * 5) +
            .1 * sin(9 * a + seed * 3 - t * 2 * pi * 6);
        final up = sin(a) < 0 ? 1 + .5 * pow(-sin(a), 2) : 1.0;
        final pt = c + Offset(cos(a) * rx * ripple, sin(a) * ry * ripple * up);
        j == 0 ? path.moveTo(pt.dx, pt.dy) : path.lineTo(pt.dx, pt.dy);
      }
      return path..close();
    }

    final random = Random(43);
    const ink = Color(0xFF0B0A0D);
    final soft = Paint()
      ..color = ink.withValues(alpha: .5)
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, 8 * scale);
    final solid = Paint()..color = ink.withValues(alpha: .94);
    final all = Path();
    final columns = (size.width / (52 * scale)).ceil().clamp(4, 14);
    for (var c = 0; c < columns; c++) {
      final x0 = (c + .5) / columns + (random.nextDouble() - .5) * .5 / columns;
      final edge = (x0 - .5).abs() * 2;
      if (edge < .35) continue; // the middle stays clear
      final tall = size.height * (.35 + .75 * pow(edge, 1.5)) * (.8 + random.nextDouble() * .4);
      final speed = 2 + random.nextInt(2), phase = random.nextDouble();
      final width = (28 + random.nextDouble() * 18) * scale;
      for (var k = 0; k < 4; k++) {
        final h = (k / 4 + t * speed + phase) % 1;
        final y = size.height + 10 * scale - h * tall;
        // They lean inwards as they rise, licking towards the middle.
        final inward = x0 < .5 ? 1 : -1;
        final x = x0 * size.width + inward * h * 24 * scale + sin((h * 1.3 + phase + t * speed) * 2 * pi) * 18 * scale;
        final grow = h < .1 ? h / .1 : 1 - (h - .1) / .9 * .8;
        final shape = wisp(Offset(x, y), width * grow * .9, width * 1.1 * grow, c * 17.0 + k);
        all.addPath(shape, Offset.zero);
      }
    }
    // All of them at once: one blur for the soft edge, not one for each flame.
    canvas.drawPath(all, soft);
    canvas.drawPath(all, solid);
    // Ash: small black flakes drifting up and sideways.
    final ash = Random(7);
    for (var i = 0; i < 16; i++) {
      final at = Offset(ash.nextDouble() * size.width + 9 * scale * sin(i + time * 4 * pi),
          (ash.nextDouble() - time) % 1 * (size.height + 16 * scale) - 8 * scale);
      final r = (1.5 + ash.nextDouble() * 2.5) * scale;
      canvas.save();
      canvas.translate(at.dx, at.dy);
      canvas.rotate((ash.nextDouble() + 2 * t) * pi);
      canvas.drawRect(Rect.fromCenter(center: Offset.zero, width: r * 2, height: r), Paint()..color = ink.withValues(alpha: .85));
      canvas.restore();
    }
  }

  /// A menacing glare that blows up: darkness closing in from the edges, a glowing red eye-light that charges up
  /// (sparks pulled into it, the flare growing), a flash, then a red explosion (a hard-edged anime fireball, a
  /// shockwave, streaks flying out, smoke), which dies back to the dark and the eye again. Once per loop.
  void _redGlare(Canvas canvas, Size size) {
    final scale = _scale(size);
    final rect = Offset.zero & size;
    const charge = .45, burst = .5, fade = .82; // where each part starts in the loop
    final center = Offset(size.width * .62, size.height * .58);
    canvas.drawRect(
      rect,
      Paint()
        ..shader = RadialGradient(
          radius: .85,
          colors: const [Color(0x00000000), Color(0x8C000000), Color(0xE6000000)],
          stops: const [.35, .75, 1],
        ).createShader(rect),
    );
    final random = Random(47);
    // Ash drifting up the whole time.
    for (var i = 0; i < 20; i++) {
      final x0 = random.nextDouble(), y0 = random.nextDouble(), phase = random.nextDouble();
      final y = (1 - ((y0 + time) % 1)) * size.height;
      final x = x0 * size.width + sin((time * 2 + phase) * 2 * pi) * 12 * scale;
      canvas.drawCircle(Offset(x, y), (.8 + random.nextDouble() * 1.2) * scale, Paint()..color = const Color(0xFFD8D4CE).withValues(alpha: .45));
    }
    void eye(double strength, double grow) {
      if (strength <= 0) return;
      final pulse = .75 + .25 * sin(time * 14 * 2 * pi);
      _halo(canvas, center, 44 * scale * grow, const Color(0xFFFF1A1A).withValues(alpha: .35 * pulse * strength));
      canvas.drawOval(
        Rect.fromCenter(center: center, width: 190 * scale * grow, height: (5 + 3 * (grow - 1)) * scale),
        Paint()
          ..color = const Color(0xFFFF3030).withValues(alpha: .8 * pulse * strength)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, 2.5 * scale),
      );
      _halo(canvas, center, 11 * scale * grow, const Color(0xFFFF2020).withValues(alpha: strength));
      canvas.drawCircle(center, 4.5 * scale * grow, Paint()..color = const Color(0xFFFFD6D6).withValues(alpha: strength));
    }

    if (time < charge) {
      // The eye, charging: after a calm start it grows, and sparks are pulled into it.
      final p = time / charge;
      final build = p < .4 ? 0.0 : (p - .4) / .6;
      eye(1, 1 + build * 1.2);
      if (build > 0) {
        for (var i = 0; i < 24; i++) {
          final angle = random.nextDouble() * 2 * pi, phase = random.nextDouble();
          final q = (build * 3 + phase) % 1; // 0 far out, 1 at the eye
          final dist = (1 - q) * (60 + random.nextDouble() * 80) * scale;
          final at = center + Offset(cos(angle), sin(angle)) * dist;
          final to = center + Offset(cos(angle), sin(angle)) * (dist + 10 * scale);
          canvas.drawLine(
            at,
            to,
            Paint()
              ..color = const Color(0xFFFF4040).withValues(alpha: build * sin(q * pi))
              ..strokeWidth = 1.5 * scale
              ..strokeCap = StrokeCap.round,
          );
        }
      }
      return;
    }
    if (time < burst) {
      // The flash.
      final p = (time - charge) / (burst - charge);
      eye(1 - p, 2.2 + p * 2);
      canvas.drawRect(rect, Paint()..color = Color.lerp(const Color(0xFFFFFFFF), const Color(0xFFFF2A2A), p)!.withValues(alpha: .75 * (1 - p * .4)));
      return;
    }
    // The explosion, and its smoke dying away.
    final p = (time - burst) / (1 - burst); // 0 to 1 over the rest of the loop
    final fadeOut = time < fade ? 1.0 : 1 - (time - fade) / (1 - fade);
    final reach = size.longestSide * .55 * (1 - pow(1 - min(p * 2.2, 1), 3)); // fast, then slowing
    // Red tint over the card while it's going off.
    canvas.drawRect(rect, Paint()..color = const Color(0xFFB00010).withValues(alpha: .3 * (1 - p)));
    // Smoke: dark lumps pushed out with the blast.
    for (var i = 0; i < 12; i++) {
      final angle = i / 12 * 2 * pi + random.nextDouble() * .4;
      final dist = reach * (.55 + random.nextDouble() * .4);
      final r = (24 + random.nextDouble() * 24) * scale * (.6 + p);
      _halo(canvas, center + Offset(cos(angle), sin(angle)) * dist, r, const Color(0xFF1A0A0C).withValues(alpha: .6 * fadeOut));
    }
    // The shockwave.
    if (p < .6) {
      final q = p / .6;
      canvas.drawCircle(
        center,
        reach * 1.15,
        Paint()
          ..color = const Color(0xFFFFB0B0).withValues(alpha: .7 * (1 - q))
          ..style = PaintingStyle.stroke
          ..strokeWidth = (8 * (1 - q) + 1) * scale
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, 3 * scale),
      );
    }
    // Streaks flying out.
    if (p < .5) {
      final q = p / .5;
      for (var i = 0; i < 22; i++) {
        final angle = random.nextDouble() * 2 * pi;
        final dir = Offset(cos(angle), sin(angle));
        final from = center + dir * reach * (.3 + q * .9);
        canvas.drawLine(
          from,
          from + dir * (30 + random.nextDouble() * 40) * scale * (1 - q),
          Paint()
            ..color = (i.isEven ? const Color(0xFFFF3030) : const Color(0xFFFFD0A0)).withValues(alpha: 1 - q)
            ..strokeWidth = 2 * scale
            ..strokeCap = StrokeCap.round,
        );
      }
    }
    // The fireball: hard-edged layers (dark red, red, orange, white), its edge boiling frame by frame, burning down.
    final burn = (1 - p * 1.25).clamp(0.0, 1.0);
    if (burn > 0) {
      for (final (color, shrink) in [
        (const Color(0xFF7A0010), 1.0),
        (const Color(0xFFE0141E), .78),
        (const Color(0xFFFF7A2A), .52),
        (const Color(0xFFFFF0E0), .28),
      ]) {
        final r = reach * .62 * shrink * (.5 + .5 * burn);
        final ball = Path();
        const steps = 26;
        final wobble = Random((shrink * 100).round());
        for (var j = 0; j <= steps; j++) {
          final a = j / steps * 2 * pi;
          final rr = r * (1 + (wobble.nextDouble() - .5) * .28 + .12 * sin(5 * a + time * 16 * pi));
          final pt = center + Offset(cos(a), sin(a)) * rr;
          j == 0 ? ball.moveTo(pt.dx, pt.dy) : ball.lineTo(pt.dx, pt.dy);
        }
        ball.close();
        canvas.drawPath(ball, Paint()..color = color.withValues(alpha: burn.clamp(0, 1) * (shrink == 1 ? .9 : 1)));
      }
    }
    // Sparks still falling after it's gone off.
    for (var i = 0; i < 16; i++) {
      final angle = random.nextDouble() * 2 * pi, speed = .6 + random.nextDouble() * .6;
      final at = center + Offset(cos(angle), sin(angle)) * reach * speed + Offset(0, p * p * 60 * scale);
      canvas.drawCircle(at, 1.6 * scale, Paint()..color = const Color(0xFFFF6040).withValues(alpha: fadeOut * (1 - p * .5)));
    }
    // The eye coming back at the end.
    if (time > fade) eye((time - fade) / (1 - fade), 1);
  }

  /// Soft grey puffs rising from the bottom, growing and fading as they go.
  void _smoke(Canvas canvas, Size size) {
    final scale = _scale(size);
    final random = Random(5);
    final count = (size.width * size.height / 9000).clamp(6, 26).round();
    for (var i = 0; i < count; i++) {
      final x0 = random.nextDouble(), phase = random.nextDouble(), shade = random.nextDouble();
      final p = (time + phase) % 1;
      final r = (16 + 34 * p) * scale;
      final y = size.height + r - p * (size.height + r * 2);
      final x = x0 * size.width + sin((p * 1.5 + phase) * 2 * pi) * 18 * scale + p * 16 * scale;
      final alpha = sin(p * pi) * .2;
      _halo(canvas, Offset(x, y), r, Color.lerp(const Color(0xFF8C8C96), const Color(0xFFD6D6DE), shade)!.withValues(alpha: alpha));
    }
  }


  /// Cartoon puffs rising from the bottom: little clouds (a few bumps) in flat grey with an ink outline, growing
  /// and fading as they go, moving continuously.
  void _inkSmoke(Canvas canvas, Size size) {
    final scale = _scale(size);
    final random = Random(5);
    final t = time;
    final count = (size.width * size.height / 12000).clamp(5, 18).round();
    for (var i = 0; i < count; i++) {
      final x0 = random.nextDouble(), phase = random.nextDouble(), shade = random.nextDouble();
      final p = (t + phase) % 1;
      final r = (10 + 22 * p) * scale;
      final y = size.height + r - p * (size.height + r * 2);
      final x = x0 * size.width + sin((p * 1.5 + phase) * 2 * pi) * 18 * scale + p * 16 * scale;
      final alpha = sin(p * pi);
      final wobble = .5 + .5 * sin(i + t * 10 * pi);
      // A single scalloped outline avoids four path unions per puff.
      final puff = Path()
        ..moveTo(x - r, y)
        ..cubicTo(x - r, y - .55 * r, x - .6 * r, y - .6 * r, x - .48 * r, y - .52 * r)
        ..cubicTo(x - .4 * r, y - (1.1 + wobble * .2) * r, x + .56 * r, y - r, x + .6 * r, y - .34 * r)
        ..cubicTo(x + 1.4 * r, y - .3 * r, x + 1.2 * r, y + .95 * r, x + .42 * r, y + .7 * r)
        ..quadraticBezierTo(x, y + 1.2 * r, x - .5 * r, y + .72 * r)
        ..quadraticBezierTo(x - 1.1 * r, y + .7 * r, x - r, y)
        ..close();
      canvas.drawPath(
        puff,
        Paint()..color = Color.lerp(const Color(0xFF9A9AA6), const Color(0xFFDCDCE4), shade)!.withValues(alpha: .55 * alpha),
      );
      canvas.drawPath(puff, _inkLine(2.2 * scale, .8 * alpha));
    }
  }

  // The ink outline uses the same sequence of 16 offsets for a given flame and colour band.
  static final _flameJitters = <int, List<double>>{};
  static List<double> _jitter(int seed) {
    final cached = _flameJitters[seed];
    if (cached != null) return cached;
    final random = Random(seed);
    final offsets = List.generate(16, (_) => (random.nextDouble() - .5) * 2.4);
    if (_flameJitters.length < 96) _flameJitters[seed] = offsets;
    return offsets;
  }

  /// Flames licking up from the bottom, drawn like a cartoon: flat colours with an ink outline that "boils" (the
  /// lines wobble a little from frame to frame, like hand-drawn animation), and sparks rising.
  void _fire(Canvas canvas, Size size) {
    final scale = _scale(size);
    final glow = Rect.fromLTRB(0, size.height * .6, size.width, size.height);
    canvas.drawRect(
      glow,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [const Color(0xFFFF5A00).withValues(alpha: .3), const Color(0x00FF5A00)],
        ).createShader(glow),
    );
    const yellow = Color(0xFFFFE08A), orange = Color(0xFFFF8A1A), red = Color(0xFFE5401A), ink = _inkColor;
    final t = time;
    final random = Random(9);
    final gap = 30 * scale;
    final tongues = (size.width / gap).ceil() + 1;
    final base = size.height * (size.height < 100 ? .29 : .15);
    final flames = List.generate(tongues, (i) {
      final x = i * gap + (random.nextDouble() - .5) * gap * .5;
      final tall = .7 + random.nextDouble() * .6;
      final beat = 2 + random.nextInt(3), phase = random.nextDouble();
      final flicker = .78 + .22 * sin((t * beat + phase) * 2 * pi);
      final sway = sin((t * (beat - 1) + phase * 2) * 2 * pi) * 4 * scale;
      return (x: x, height: base * tall * flicker, sway: sway, lean: random.nextBool() ? 1.0 : -1.0);
    });
    final bottom = size.height + 4 * scale;
    // One flame: a teardrop with wavy sides and a curled tip, its points nudged a little each frame.
    Path tongue(double x, double h, double w, double sway, double lean, List<double> wobble) {
      var index = 0;
      double j() => wobble[index++] * scale;
      final tip = Offset(x + sway + lean * w * .35 + j(), bottom - h + j());
      return Path()
        ..moveTo(x - w + j(), bottom)
        ..cubicTo(x - w * 1.15 + j(), bottom - h * .3, x - w * .2 + j(), bottom - h * .45, x - w * .55 + j(), bottom - h * .62 + j())
        ..cubicTo(x - w * .7 + j(), bottom - h * .78, tip.dx - lean * w * .5 + j(), tip.dy + h * .12, tip.dx, tip.dy)
        ..cubicTo(tip.dx + lean * w * .1 + j(), tip.dy + h * .25, x + w * .6 + j(), bottom - h * .5, x + w * .5 + j(), bottom - h * .35 + j())
        ..cubicTo(x + w * .9 + j(), bottom - h * .3, x + w * 1.1 + j(), bottom - h * .15, x + w + j(), bottom)
        ..close();
    }

    final outline = Paint()
      ..color = ink.withValues(alpha: .85)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2 * scale
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;
    for (final (color, height, width) in const [(red, 1.0, 1.0), (orange, .68, .66), (yellow, .38, .4)]) {
      final fill = Paint()..color = color;
      final w = gap * .62 * width, band = (height * 10).round();
      for (var i = 0; i < flames.length; i++) {
        final f = flames[i];
        final path = tongue(f.x, f.height * height, w, f.sway, f.lean, _jitter(i * 31 + band));
        canvas.drawPath(path, fill);
        canvas.drawPath(path, outline);
      }
    }
    // Sparks: little inked diamonds, on the same frames as the flames.
    final sparks = (size.width / 34).clamp(3, 16).round();
    for (var i = 0; i < sparks; i++) {
      final x0 = random.nextDouble(), phase = random.nextDouble();
      final p = (t + phase) % 1;
      final y = size.height - p * size.height * .6;
      final x = x0 * size.width + sin((p * 3 + phase) * 2 * pi) * 10 * scale;
      final r = 3 * scale * (1 - p * .6);
      final spark = Path()
        ..moveTo(x, y - r)
        ..lineTo(x + r * .6, y)
        ..lineTo(x, y + r)
        ..lineTo(x - r * .6, y)
        ..close();
      canvas.drawPath(spark, Paint()..color = yellow.withValues(alpha: 1 - p));
      canvas.drawPath(
        spark,
        Paint()
          ..color = ink.withValues(alpha: (1 - p) * .8)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2 * scale
          ..strokeJoin = StrokeJoin.round,
      );
    }
  }

  /// Cartoon waves along the bottom: flat blue bands with an ink outline along their tops, moving continuously,
  /// and inked bubbles rising.
  void _water(Canvas canvas, Size size) {
    final scale = _scale(size);
    final t = time;
    final wobble = Random(17);
    Path wave(double level, double amp, double length, double shift, {bool open = false}) {
      final path = Path();
      for (var x = -4.0; x <= size.width + 8; x += 8) {
        final y = level + sin((x / length + shift) * 2 * pi) * amp + (wobble.nextDouble() - .5) * 1.4 * scale;
        x < 0 ? path.moveTo(x, y) : path.lineTo(x, y);
      }
      if (open) return path;
      return path
        ..lineTo(size.width + 8, size.height + 4)
        ..lineTo(-4, size.height + 4)
        ..close();
    }

    final back = (level: size.height * .83, amp: 7 * scale, length: 220 * scale, shift: -t * 2);
    final front = (level: size.height * .88, amp: 6 * scale, length: 160 * scale, shift: t * 3);
    canvas.drawPath(wave(back.level, back.amp, back.length, back.shift), Paint()..color = const Color(0xFF2386C4).withValues(alpha: .75));
    canvas.drawPath(wave(back.level, back.amp, back.length, back.shift, open: true), _inkLine(2 * scale, .7));
    canvas.drawPath(wave(front.level, front.amp, front.length, front.shift), Paint()..color = const Color(0xFF3FB4EC));
    final top = wave(front.level, front.amp, front.length, front.shift, open: true);
    canvas.drawPath(top, _inkLine(2.2 * scale));
    // A white highlight just under the front wave's top, like a doodled shine.
    canvas.save();
    canvas.translate(0, 4 * scale);
    canvas.drawPath(
      top,
      Paint()
        ..color = Colors.white.withValues(alpha: .6)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6 * scale
        ..strokeCap = StrokeCap.round,
    );
    canvas.restore();
    // Bubbles.
    final random = Random(13);
    final count = (size.width / 26).clamp(4, 20).round();
    for (var i = 0; i < count; i++) {
      final x0 = random.nextDouble(), phase = random.nextDouble();
      final speed = 1 + random.nextInt(2);
      final p = (t * speed + phase) % 1;
      final r = (2.5 + random.nextDouble() * 3) * scale;
      final y = size.height + r - p * size.height * .55;
      final x = x0 * size.width + sin((p * 3 + phase) * 2 * pi) * 5 * scale;
      final alpha = p < .1 ? p / .1 : 1 - (p - .1) / .9;
      final c = Offset(x, y);
      canvas.drawCircle(c, r, Paint()..color = const Color(0xFFBFEAFF).withValues(alpha: .35 * alpha));
      canvas.drawCircle(c, r, _inkLine(1.4 * scale, .7 * alpha));
      canvas.drawCircle(c + Offset(-r * .35, -r * .35), r * .25, Paint()..color = Colors.white.withValues(alpha: .9 * alpha));
    }
  }

  /// A die in the top right corner that tumbles in when the card opens and lands on [face].
  void _dice(Canvas canvas, Size size) {
    final scale = _scale(size);
    final side = 38 * scale;
    final ease = Curves.easeOutCubic.transform(roll);
    // It rolls in from the left along the banner, spinning, with a bounce or two, and settles in the corner.
    final rest = Offset(size.width - side * .9, side * .9);
    final from = Offset(size.width - side * 5, side * .9);
    final bounce = (1 - roll) * (sin(roll * 3 * pi)).abs() * side * .8;
    final center = Offset.lerp(from, rest, ease)! - Offset(0, bounce);
    final angle = (1 - ease) * 3 * pi;
    // While it tumbles, the faces flicker; it shows its own face once it's nearly still.
    final shown = roll > .8 ? face : (Random((roll * 14).floor() + face * 17).nextInt(6) + 1);
    canvas.save();
    canvas.translate(center.dx, center.dy);
    // Shadow.
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset(0, side * .12 + bounce), width: side * .95, height: side * .95),
        Radius.circular(side * .2),
      ),
      Paint()
        ..color = Colors.black.withValues(alpha: .45)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, side * .12),
    );
    canvas.rotate(angle);
    final body = RRect.fromRectAndRadius(Rect.fromCenter(center: Offset.zero, width: side, height: side), Radius.circular(side * .2));
    canvas.drawRRect(
      body,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFFFFFFFF), Color(0xFFDADAE2)],
        ).createShader(body.outerRect),
    );
    canvas.drawRRect(
      body,
      Paint()
        ..color = Colors.black.withValues(alpha: .15)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1 * scale,
    );
    // Pips, on a 3 by 3 grid (-1, 0, 1).
    const pips = {
      1: [(0, 0)],
      2: [(-1, -1), (1, 1)],
      3: [(-1, -1), (0, 0), (1, 1)],
      4: [(-1, -1), (1, -1), (-1, 1), (1, 1)],
      5: [(-1, -1), (1, -1), (0, 0), (-1, 1), (1, 1)],
      6: [(-1, -1), (1, -1), (-1, 0), (1, 0), (-1, 1), (1, 1)],
    };
    final pip = Paint()..color = shown == 1 ? const Color(0xFFD7263D) : const Color(0xFF1A1A22);
    final gap = side * .27, r = side * (shown == 1 ? .13 : .085);
    for (final (x, y) in pips[shown]!) {
      canvas.drawCircle(Offset(x * gap, y * gap), r, pip);
    }
    canvas.restore();
  }

  static final _glyphs = <(String, int, double), TextPainter>{};

  /// [text] in [color], [size] high, centred on [at].
  static void _glyph(Canvas canvas, String text, Color color, double size, Offset at) {
    final key = (text, color.toARGB32(), (size * 4).round() / 4);
    if (_glyphs.length >= 300 && !_glyphs.containsKey(key)) {
      _glyphs.remove(_glyphs.keys.first)!.dispose();
    }
    final painter = _glyphs[key] ??= TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(color: color, fontSize: key.$3, fontWeight: FontWeight.w800, height: 1),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    painter.paint(canvas, at - Offset(painter.width / 2, painter.height / 2));
  }

  static const _slotSymbols = ['7', '★', '♦', '♥', '♣', '\$'];
  static const _slotColors = [
    Color(0xFFE3263A),
    Color(0xFFE8A800),
    Color(0xFF2F8FE8),
    Color(0xFFE3263A),
    Color(0xFF2E2E36),
    Color(0xFF2EAE5A),
  ];

  static ({List<int> symbols, bool won}) _slotOutcome(int seed) {
    final random = Random(seed);
    final jackpot = random.nextInt(4) == 0;
    final symbols = [for (var i = 0; i < 3; i++) jackpot ? 0 : random.nextInt(_slotSymbols.length)];
    return (symbols: symbols, won: symbols[0] == symbols[1] && symbols[1] == symbols[2]);
  }

  /// A little slot machine in the top right corner: its three reels spin when the card opens and stop one by one.
  /// Now and then it's three sevens (or any three alike), and the machine glows.
  void _slots(Canvas canvas, Size size) {
    final scale = _scale(size);
    final rw = 16 * scale, rh = 22 * scale, gap = 3 * scale, pad = 4 * scale;
    final box = Rect.fromLTWH(size.width - (rw * 3 + gap * 2 + pad * 2) - 8 * scale, 8 * scale, rw * 3 + gap * 2 + pad * 2, rh + pad * 2);
    final outcome = _slotOutcome(seed);
    if (outcome.won && roll >= 1) {
      final pulse = .5 + .5 * sin(time * 6 * 2 * pi);
      canvas.drawRRect(
        RRect.fromRectAndRadius(box.inflate(3 * scale), Radius.circular(8 * scale)),
        Paint()
          ..color = const Color(0xFFFFD36B).withValues(alpha: .35 + .4 * pulse)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, 8 * scale),
      );
    }
    canvas.drawRRect(
      RRect.fromRectAndRadius(box.shift(Offset(0, 2 * scale)), Radius.circular(6 * scale)),
      Paint()
        ..color = Colors.black.withValues(alpha: .45)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, 4 * scale),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(box, Radius.circular(6 * scale)),
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFFFFE39A), Color(0xFFB8860B)],
        ).createShader(box),
    );
    for (var i = 0; i < 3; i++) {
      final reel = Rect.fromLTWH(box.left + pad + i * (rw + gap), box.top + pad, rw, rh);
      canvas.save();
      canvas.clipRRect(RRect.fromRectAndRadius(reel, Radius.circular(3 * scale)));
      canvas.drawRect(
        reel,
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFFA8A8B2), Color(0xFFFFFFFF), Color(0xFFA8A8B2)],
          ).createShader(reel),
      );
      // The strip of symbols runs down past the window and stops on the reel's own symbol (at 100).
      final stop = .45 + i * .2;
      final e = Curves.easeOutBack.transform((roll / stop).clamp(0.0, 1.0));
      final at = 100 + (10 + i * 4) * (1 - e);
      for (var k = at.floor() - 1; k <= at.ceil() + 1; k++) {
        final symbol = k == 100 ? outcome.symbols[i] : (k * 5 + i * 3 + seed) % _slotSymbols.length;
        final y = reel.center.dy + (k - at) * rh * .8;
        _glyph(canvas, _slotSymbols[symbol], _slotColors[symbol], 13 * scale, Offset(reel.center.dx, y));
      }
      canvas.restore();
    }
    canvas.drawLine(
      Offset(box.left + pad * .5, box.center.dy),
      Offset(box.right - pad * .5, box.center.dy),
      Paint()
        ..color = const Color(0xFFE3263A).withValues(alpha: .45)
        ..strokeWidth = 1 * scale,
    );
  }

  /// A royal flush dealt into a fan in the top right corner when the card opens: the cards slide in face down, then
  /// turn over one by one.
  void _cards(Canvas canvas, Size size) {
    final scale = _scale(size);
    final w = 20 * scale, h = 28 * scale, stem = 18 * scale;
    final suit = const ['♠', '♥', '♦', '♣'][seed % 4];
    final ink = suit == '♥' || suit == '♦' ? const Color(0xFFD7263D) : const Color(0xFF1A1A22);
    const ranks = ['10', 'J', 'Q', 'K', 'A'];
    final pivot = Offset(size.width - 40 * scale, 12 * scale + h + stem);
    final card = Rect.fromLTWH(-w / 2, -h - stem, w, h);
    final corner = Radius.circular(3 * scale);
    for (var i = 0; i < 5; i++) {
      final p = Curves.easeOutCubic.transform(((roll - i * .1) / .4).clamp(0.0, 1.0));
      if (p <= 0) continue;
      final flip = ((roll - .7 - i * .05) / .12).clamp(0.0, 1.0);
      canvas.save();
      canvas.translate(pivot.dx - (1 - p) * 140 * scale, pivot.dy - (1 - p) * 10 * scale);
      canvas.rotate((i - 2) * .22 * p - (1 - p) * 1.2);
      canvas.drawRRect(
        RRect.fromRectAndCorners(card.shift(Offset(1 * scale, 2 * scale)), topLeft: corner, topRight: corner, bottomLeft: corner, bottomRight: corner),
        Paint()
          ..color = Colors.black.withValues(alpha: .4)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, 3 * scale),
      );
      // Turning over: narrow to nothing showing its back, then widen showing its face.
      canvas.translate(0, card.center.dy);
      canvas.scale(max((flip < .5 ? 1 - flip * 2 : flip * 2 - 1), .03), 1);
      canvas.translate(0, -card.center.dy);
      final shape = RRect.fromRectAndRadius(card, corner);
      if (flip < .5) {
        canvas.drawRRect(shape, Paint()..color = const Color(0xFFB0202E));
        canvas.drawRRect(
          shape.deflate(2 * scale),
          Paint()
            ..color = Colors.white.withValues(alpha: .7)
            ..style = PaintingStyle.stroke
            ..strokeWidth = .8 * scale,
        );
        _glyph(canvas, '◆', Colors.white.withValues(alpha: .6), 9 * scale, card.center);
      } else {
        canvas.drawRRect(shape, Paint()..color = Colors.white);
        canvas.drawRRect(
          shape,
          Paint()
            ..color = Colors.black.withValues(alpha: .2)
            ..style = PaintingStyle.stroke
            ..strokeWidth = .8 * scale,
        );
        _glyph(canvas, ranks[i], ink, 7 * scale, card.topLeft + Offset(5 * scale, 5.5 * scale));
        _glyph(canvas, suit, ink, 12 * scale, card.center + Offset(0, 2 * scale));
      }
      canvas.restore();
    }
  }

  static const _wheel = [0, 32, 15, 19, 4, 21, 2, 25, 17, 34, 6, 27, 13, 36, 11, 30, 8, 23, 10, 5, 24, 16, 33, 1, 20, 14, 31, 9, 22, 18, 29, 7, 28, 12, 35, 3, 26];
  static const _reds = {1, 3, 5, 7, 9, 12, 14, 16, 18, 19, 21, 23, 25, 27, 30, 32, 34, 36};

  static Color _pocket(int number) => number == 0
      ? const Color(0xFF1E9E4A)
      : _reds.contains(number)
      ? const Color(0xFFC8202F)
      : const Color(0xFF16161A);

  /// A roulette wheel in the top right corner, spun when the card opens: the ball runs round the other way, drops
  /// into a pocket, and the number shows under the wheel. Afterwards the wheel keeps turning slowly.
  void _roulette(Canvas canvas, Size size) {
    final scale = _scale(size);
    final radius = 24 * scale;
    final c = Offset(size.width - radius - 10 * scale, radius + 10 * scale);
    final e = Curves.easeOutCubic.transform(roll);
    final wheel = (time + e * 2) * 2 * pi;
    final n = _wheel.length, step = 2 * pi / n;
    _halo(canvas, c + Offset(0, 2 * scale), radius + 2 * scale, Colors.black.withValues(alpha: .5));
    final rim = Rect.fromCircle(center: c, radius: radius + 2 * scale);
    canvas.drawCircle(
      c,
      radius + 2 * scale,
      Paint()
        ..shader = const SweepGradient(
          colors: [Color(0xFF8B5A2B), Color(0xFFFFD36B), Color(0xFF8B5A2B), Color(0xFFFFD36B), Color(0xFF8B5A2B)],
        ).createShader(rim),
    );
    canvas.drawCircle(c, radius, Paint()..color = const Color(0xFF2A1A10));
    final outer = radius * .82, inner = radius * .5;
    final pocket = Paint();
    for (var i = 0; i < n; i++) {
      pocket.color = _pocket(_wheel[i]);
      canvas.drawArc(Rect.fromCircle(center: c, radius: outer), wheel + i * step - pi / 2 - step / 2, step, true, pocket);
    }
    canvas.drawCircle(
      c,
      outer,
      Paint()
        ..color = const Color(0xFFFFD36B).withValues(alpha: .6)
        ..style = PaintingStyle.stroke
        ..strokeWidth = .8 * scale,
    );
    final hub = Rect.fromCircle(center: c, radius: inner);
    canvas.drawCircle(
      c,
      inner,
      Paint()
        ..shader = const RadialGradient(colors: [Color(0xFFFFD36B), Color(0xFF8B5A2B), Color(0xFF3A2414)]).createShader(hub),
    );
    final spoke = Paint()
      ..color = const Color(0xFFFFE9A8)
      ..strokeWidth = 1.4 * scale
      ..strokeCap = StrokeCap.round;
    for (var k = 0; k < 4; k++) {
      final a = wheel + k * pi / 2;
      canvas.drawLine(c, c + Offset(cos(a), sin(a)) * inner * .7, spoke);
    }
    // The ball: round the outside the other way, then into its pocket, then round with the wheel.
    final win = seed % n;
    final eb = Curves.easeOutCubic.transform((roll / .85).clamp(0.0, 1.0));
    final angle = wheel + win * step - pi / 2 + (1 - eb) * 10 * pi;
    final drop = Curves.easeIn.transform(((roll - .5) / .35).clamp(0.0, 1.0));
    final track = radius * .91, rest = outer - 3 * scale;
    final bounce = drop > 0 && drop < 1 ? sin(drop * 3 * pi).abs() * (1 - drop) * 3 * scale : 0.0;
    final ball = c + Offset(cos(angle), sin(angle)) * (track + (rest - track) * drop + bounce);
    canvas.drawCircle(
      ball,
      2.4 * scale,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-.4, -.4),
          colors: const [Color(0xFFFFFFFF), Color(0xFFB8B8C2)],
        ).createShader(Rect.fromCircle(center: ball, radius: 2.4 * scale)),
    );
    if (roll > .9) {
      final number = _wheel[win];
      final alpha = ((roll - .9) / .1).clamp(0.0, 1.0);
      final label = RRect.fromRectAndRadius(
        Rect.fromCenter(center: c + Offset(0, radius + 11 * scale), width: 20 * scale, height: 13 * scale),
        Radius.circular(6.5 * scale),
      );
      canvas.drawRRect(label, Paint()..color = _pocket(number).withValues(alpha: alpha));
      canvas.drawRRect(
        label,
        Paint()
          ..color = const Color(0xFFFFD36B).withValues(alpha: .8 * alpha)
          ..style = PaintingStyle.stroke
          ..strokeWidth = .8 * scale,
      );
      _glyph(canvas, '$number', Colors.white.withValues(alpha: alpha), 8 * scale, label.center);
    }
  }

  /// A pixel-art scene, all in square blocks: clouds drifting across, stars twinkling and a coin spinning and bouncing
  /// along the bottom (its blocky border is the Pixel frame: [_pixelFrame]).
  void _pixels(Canvas canvas, Size size) {
    final p = max(2.0, (4 * _scale(size)).roundToDouble()); // one pixel of the art
    final paint = Paint()..isAntiAlias = false;
    void sprite(List<String> rows, Offset at, Map<String, Color> colours, {double alpha = 1, double squeeze = 1}) {
      final width = rows.first.length;
      for (var y = 0; y < rows.length; y++) {
        for (var x = 0; x < width; x++) {
          final c = colours[rows[y][x]];
          if (c == null) continue;
          paint.color = c.withValues(alpha: c.a * alpha);
          final left = at.dx + ((x - width / 2) * squeeze + width / 2) * p;
          canvas.drawRect(Rect.fromLTWH(left, at.dy + y * p, max(1.0, p * squeeze), p), paint);
        }
      }
    }

    // Clouds, slowly crossing; each comes round again where it left, so the loop doesn't jump.
    const cloud = [
      '....wwww....',
      '..wwwwwwww..',
      '.wwwwwwwwwww',
      'wwwwwwwwwwww',
      '.ssssssssss.',
    ];
    final cloudColours = {'w': const Color(0x33FFFFFF), 's': const Color(0x1FB9C8FF)};
    final clouds = Random(5);
    for (var i = 0; i < 3; i++) {
      final y = size.height * (.12 + clouds.nextDouble() * .6);
      final x0 = clouds.nextDouble();
      final span = size.width + 14 * p;
      final x = ((x0 + time * (i.isEven ? 1 : 2)) % 1) * span - 13 * p;
      sprite(cloud, Offset(x, y), cloudColours);
    }

    // Stars: a dot, now and then growing to a cross and back.
    final stars = Random(9);
    final count = (size.width * size.height / 5000).clamp(6, 40).round();
    for (var i = 0; i < count; i++) {
      final cx = ((stars.nextDouble() * size.width) / p).floorToDouble() * p;
      final cy = ((stars.nextDouble() * size.height * .85) / p).floorToDouble() * p;
      final phase = stars.nextDouble();
      final tint = [const Color(0xFFFFFFFF), const Color(0xFFFFE066), const Color(0xFF7CE3FF)][stars.nextInt(3)];
      final glint = sin(((time * 2 + phase) % 1) * 2 * pi);
      paint.color = tint.withValues(alpha: .45 + .35 * glint.abs());
      canvas.drawRect(Rect.fromLTWH(cx, cy, p, p), paint);
      if (glint > .55) {
        paint.color = tint.withValues(alpha: .5 * glint);
        for (final d in const [Offset(1, 0), Offset(-1, 0), Offset(0, 1), Offset(0, -1)]) {
          canvas.drawRect(Rect.fromLTWH(cx + d.dx * p, cy + d.dy * p, p, p), paint);
        }
      }
    }

    // The coin: spinning (narrowing to its edge and back) and bouncing along the bottom.
    const coin = [
      '..yyyy..',
      '.yYYYYy.',
      'yYYoYYYy',
      'yYYoYYYy',
      'yYYoYYYy',
      'yYYoYYYy',
      '.yYYYYy.',
      '..yyyy..',
    ];
    final coinColours = {'y': const Color(0xFFB8860B), 'Y': const Color(0xFFFFD84D), 'o': const Color(0xFFFFF4B0)};
    final hop = (time * 4) % 1; // four bounces a loop
    final cx = (time * (size.width + 8 * p) - 8 * p) % (size.width + 8 * p) - 4 * p;
    final cy = size.height - 14 * p - sin(hop * pi) * 6 * p;
    final squeeze = cos(time * 8 * pi).abs();
    sprite(coin, Offset(cx, cy), coinColours, squeeze: max(.15, squeeze));
  }

  // Bounded across cards of different sizes. The rim geometry stays fixed as
  // sparks, waves and petals move along it.
  static final _rims = <(Size, double, double, double), List<(Offset, Offset)>>{};

  // Interpolate sub-pixel movement between cached samples of the rim.
  static (Offset, Offset) _along(List<(Offset, Offset)> points, double index) {
    final i = index.floor();
    final (a, u) = points[i % points.length];
    final (b, v) = points[(i + 1) % points.length];
    return (Offset.lerp(a, b, index - i)!, Offset.lerp(u, v, index - i)!);
  }

  /// Points round the card's edge, [inset] in from it and about [step] apart, each with the way into the card.
  List<(Offset, Offset)> _edgePoints(Size size, double inset, double step) {
    final key = (size, radius, inset, step);
    final cached = _rims[key];
    if (cached != null) return cached;
    final path = Path()
      ..addRRect(RRect.fromRectAndRadius((Offset.zero & size).deflate(inset), Radius.circular(max(0, radius - inset))));
    final center = size.center(Offset.zero);
    final points = <(Offset, Offset)>[];
    for (final metric in path.computeMetrics()) {
      final n = max(8, (metric.length / step).round());
      for (var i = 0; i < n; i++) {
        final tangent = metric.getTangentForOffset(i / n * metric.length)!;
        final p = tangent.position;
        var inward = Offset(-tangent.vector.dy, tangent.vector.dx);
        // The card is convex, so the way in always points towards its middle.
        if (inward.dx * (center.dx - p.dx) + inward.dy * (center.dy - p.dy) < 0) inward = -inward;
        points.add((p, inward / max(inward.distance, 1e-6)));
      }
    }
    if (_rims.length >= 16) _rims.remove(_rims.keys.first);
    return _rims[key] = points;
  }

  /// A flame shape standing on the edge at [base], reaching [length] towards [dir] (a unit vector), [width] wide at
  /// its foot, its tip swung sideways by [sway] (-1 to 1) and hooked like an anime flame.
  static void _addFlame(Path path, Offset base, Offset dir, double length, double width, double sway) {
    final side = Offset(-dir.dy, dir.dx);
    final tip = base + dir * length + side * sway * length * .35;
    path
      ..moveTo(base.dx - side.dx * width, base.dy - side.dy * width)
      ..cubicTo(
        base.dx - side.dx * width * .9 + dir.dx * length * .45,
        base.dy - side.dy * width * .9 + dir.dy * length * .45,
        tip.dx - side.dx * width * (.4 - sway * .5) - dir.dx * length * .2,
        tip.dy - side.dy * width * (.4 - sway * .5) - dir.dy * length * .2,
        tip.dx,
        tip.dy,
      )
      ..cubicTo(
        tip.dx + side.dx * width * .15 - dir.dx * length * .35,
        tip.dy + side.dy * width * .15 - dir.dy * length * .35,
        base.dx + side.dx * width * .9 + dir.dx * length * .4,
        base.dy + side.dy * width * .9 + dir.dy * length * .4,
        base.dx + side.dx * width,
        base.dy + side.dy * width,
      )
      ..close();
  }

  /// The way a flame at [inward] on the edge reaches: into the card and upwards, as fire rises.
  static Offset _flameWay(Offset inward, double rise) {
    final d = inward + Offset(0, -rise);
    return d / d.distance;
  }

  // Blur only the stroke mask. The solid rim and the card contents stay sharp.
  static void _rimGlow(Canvas canvas, RRect edge, Color color, double width, {Shader? shader}) {
    if (shader == null && _keptRimGlow(canvas, edge, color, width)) return;
    canvas.drawRRect(
      edge,
      Paint()
        ..color = color
        ..shader = shader
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, min(12.0, width * .75)),
    );
  }

  /// The glow from a kept picture of a small rim, stretched along the sides, so the blur isn't worked out again for
  /// every frame. It's kept in white and coloured as it's drawn; a pulsing [width] goes in quarter steps.
  static bool _keptRimGlow(Canvas canvas, RRect edge, Color color, double width) {
    final glow = _glowPicture(edge, (width * 4).round() / 4);
    if (glow == null) return false;
    final (layer, out, pixels, ratio) = glow;
    final area = edge.outerRect.inflate(out);
    canvas.save();
    canvas.scale(1 / ratio);
    canvas.drawImageNine(
      layer.image,
      Rect.fromLTWH(pixels / 2 - 1, pixels / 2 - 1, 2, 2),
      Rect.fromLTRB(area.left * ratio, area.top * ratio, area.right * ratio, area.bottom * ratio),
      Paint()
        ..filterQuality = FilterQuality.low
        ..colorFilter = ColorFilter.mode(color, BlendMode.srcIn),
    );
    canvas.restore();
    return true;
  }

  /// [_keptRimGlow] in a gradient of [colors] that goes round the card and is [turn] of the way round (0 to 1): a
  /// white picture like that one, on a mesh whose points each have the gradient's colour there.
  static bool _keptTurningGlow(Canvas canvas, RRect edge, List<Color> colors, double turn, double width) {
    // Colours that don't come back to the first one meet in a hard line, which a mesh would smear.
    if (colors.length < 2 || colors.first != colors.last) return false;
    final glow = _glowPicture(edge, width, turning: true);
    if (glow == null) return false;
    final (layer, out, pixels, ratio) = glow;
    final meshes = layer.meshes, at = edge.outerRect;
    final known = meshes.containsKey(at);
    if (!known && meshes.length >= 16) meshes.remove(meshes.keys.first);
    final mesh = meshes[at] ??= known ? _GlowMesh(at.inflate(out), pixels, ratio) : null;
    if (mesh == null) return false;
    mesh.draw(canvas, layer.shader, colors, turn);
    return true;
  }

  /// The kept picture of the glow [width] wide round a small card with [edge]'s corners, in white: with how far it
  /// reaches out of the edge, how many pixels it is each way, and how many of them make one unit. Null while there's
  /// none, and for a card too small for its corners.
  static (_LayerImage, double, int, double)? _glowPicture(RRect edge, double width, {bool turning = false}) {
    final sigma = min(12.0, width * .75);
    final out = (width / 2 + sigma * 3).ceilToDouble();
    final radius = edge.tlRadiusX;
    // From the outside of the glow to where it's straight and the same all along. For a turning glow past the last
    // trace of the corner's blur: it's on small cards too, where a little less shows.
    final corner = (out + (turning ? radius + sigma * 3 : max(radius, out))).ceilToDouble();
    if (edge.width + out * 2 < corner * 2 + 2 || edge.height + out * 2 < corner * 2 + 2) return null;
    final ratio = _Layers.pixelRatio;
    final pixels = (corner * ratio).ceil() * 2 + 2;
    final layer = _Layers.layer(('rim glow', radius, width, corner, ratio), pixels, pixels, (kept) {
      kept.scale(ratio);
      kept.drawRRect(
        RRect.fromRectAndRadius((Offset.zero & Size.square(pixels / ratio)).deflate(out), Radius.circular(radius)),
        Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = width
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, sigma),
      );
    });
    return layer == null ? null : (layer, out, pixels, ratio);
  }

  /// The glow frame (goes with the Glow effects): a soft glow in the frame's colour that breathes, a fine bright line,
  /// out-of-focus lights going round the edge both ways, and petals drifting across both sides of the border.
  void _glowEdge(Canvas canvas, Size size, List<Color> colors) {
    final scale = _scale(size);
    final color = colors.first, light = colors.last;
    final t = turn;
    final pulse = .5 + .5 * sin(t * 3 * 2 * pi);
    final edge = RRect.fromRectAndRadius((Offset.zero & size).deflate(1.5), Radius.circular(radius));
    _rimGlow(canvas, edge, color.withValues(alpha: .4 + .3 * pulse), 8 * scale + 3);
    canvas.drawRRect(
      edge,
      Paint()
        ..color = Color.lerp(color, light, .3 + .4 * pulse)!
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2 * scale + 1,
    );
    final points = _edgePoints(size, 2, 3);
    // Lights going round, three one way and two the other.
    for (var i = 0; i < 5; i++) {
      final at = ((i.isEven ? t : -t) + i / 5) % 1;
      final (p, _) = _along(points, at * points.length);
      final r = (6 + 2.5 * sin((t * 4 + i * .3) * 2 * pi)) * scale + 2;
      canvas.drawCircle(p, r * 2, Paint()..shader = _softDisc(p, r, color.withValues(alpha: .85)));
      canvas.drawCircle(p, 1.4 * scale + .8, Paint()..color = light);
    }
    // Petals coming off the edge, drifting up, turning, fading out.
    final random = Random(57);
    final count = (points.length / 14).clamp(8, 30).round();
    for (var i = 0; i < count; i++) {
      final from = random.nextDouble(), phase = random.nextDouble();
      final life = (t * 2 + phase) % 1;
      final (p, inward) = points[(from * points.length).floor()];
      final at = p + inward * life * (i.isEven ? 26.0 : -18.0) * scale + Offset(sin((life + phase) * 2 * pi) * 5 * scale, -life * 12 * scale);
      final len = (3 + random.nextDouble() * 3.5) * scale + .8;
      final spin = phase * 2 * pi + life * 2 * pi * (random.nextBool() ? 1 : -1);
      final squash = .35 + .3 * cos(spin * 2).abs();
      final alpha = sin(life * pi);
      canvas.save();
      canvas.translate(at.dx, at.dy);
      canvas.rotate(spin);
      final petal = Path()
        ..moveTo(-len, 0)
        ..quadraticBezierTo(0, -len * squash, len, 0)
        ..quadraticBezierTo(0, len * squash, -len, 0)
        ..close();
      _halo(canvas, Offset.zero, len * .72, color.withValues(alpha: .55 * alpha));
      canvas.drawPath(petal, Paint()..color = light.withValues(alpha: alpha));
      canvas.restore();
    }
  }

  // The flame roots, directions and variation are fixed for the lifetime of a sampled rim. Use the same bounded
  // lifetime as _rims, including when a card is resized. Only flicker, length and sway change on each tick.
  static final _darkRoots = Expando<List<_FlameRoot>>();
  static final _blazeRoots = Expando<List<_FlameRoot>>();

  List<_FlameRoot> _flameRoots(List<(Offset, Offset)> points, Size size, double scale, {required bool dark}) {
    final roots = dark ? _darkRoots : _blazeRoots;
    return roots[points] ??= List.generate(points.length, (i) {
      final (p, inward) = points[i];
      final random = Random(dark ? i * 31 + 7 : i * 17 + 3);
      final low = p.dy / size.height;
      return (
        phase: random.nextDouble(),
        length: ((dark ? 9 : 10) + 30 * low * low) * scale + 4,
        variation: .7 + random.nextDouble() * (dark ? .6 : .5),
        width: ((dark ? 7.0 : 7.5) + random.nextDouble() * 4) * scale + 1.5,
        way: _flameWay(inward, dark ? .9 : .8),
        outer: _flameWay(-inward, .5),
      );
    });
  }

  /// The dark flame frame (goes with the Dark flames): a haze of the frame's colour glowing along the inside of the
  /// edge, a black ink border, tattered black flames licking in from it and up (tallest along the bottom), flickering
  /// and flakes of black ash.
  void _darkFlameEdge(Canvas canvas, Size size, List<Color> colors) {
    final scale = _scale(size);
    final haze = colors.first;
    const ink = Color(0xFF0B0A0D);
    final t = turn;
    final edge = RRect.fromRectAndRadius((Offset.zero & size).deflate(1.5), Radius.circular(radius));
    _rimGlow(canvas, edge, haze.withValues(alpha: .6), 14 * scale + 4);
    final points = _edgePoints(size, 0, 10 * scale + 3);
    final roots = _flameRoots(points, size, scale, dark: true);
    final flames = Path();
    for (var i = 0; i < points.length; i++) {
      final p = points[i].$1;
      final root = roots[i], phase = root.phase;
      final flicker = .65 + .35 * sin((t * 6 + phase) * 2 * pi) + sin(24 * pi * t + i) * .15;
      final length = root.length * flicker * root.variation;
      final width = root.width;
      final sway = sin((t * 4 + phase) * 2 * pi);
      if (i % 3 == 0) {
        _addFlame(flames, p, root.outer, (7 + 10 * flicker) * scale, width * .7, sway);
      }
      _addFlame(flames, p, root.way, length, width, sway);
    }
    canvas.drawPath(
      flames,
      Paint()
        ..color = ink.withValues(alpha: .5)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, 5 * scale + 1),
    );
    canvas.drawPath(flames, Paint()..color = ink.withValues(alpha: .94));
    canvas.drawRRect(
      edge,
      Paint()
        ..color = ink
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3 * scale + 1.5,
    );
    // Ash flying off the flames.
    final ash = Random(11);
    for (var i = 0; i < 10; i++) {
      final (p, inward) = points[ash.nextInt(points.length)];
      final life = (t * 3 + ash.nextDouble()) % 1;
      final at = p + (inward * (16 + ash.nextDouble() * 26) + const Offset(0, -12)) * (scale * life);
      final r = ((1.2 + ash.nextDouble() * 2) * scale + .4) * sin(life * pi);
      canvas.save();
      canvas.translate(at.dx, at.dy);
      canvas.rotate((ash.nextDouble() + 2 * t) * pi);
      canvas.drawRect(Rect.fromCenter(center: Offset.zero, width: r * 2, height: r), Paint()..color = ink.withValues(alpha: .85));
      canvas.restore();
    }
  }

  /// The void frame (goes with the Purple orb): a violet edge glowing and beating, bright pulses running round it,
  /// streaks of light racing along just inside it, and flickering specks.
  void _voidEdge(Canvas canvas, Size size, List<Color> colors) {
    final scale = _scale(size);
    final deep = colors.first, mid = colors[1 % colors.length], core = colors.last;
    final t = turn;
    final beat = .5 + .5 * sin(t * 6 * 2 * pi); // 6 beats a loop, like the orb
    final edge = RRect.fromRectAndRadius((Offset.zero & size).deflate(1.5), Radius.circular(radius));
    _rimGlow(canvas, edge, deep.withValues(alpha: .5 + .25 * beat), 12 * scale + 3);
    canvas.drawRRect(
      edge,
      Paint()
        ..color = Color.lerp(deep, mid, .5 + .5 * beat)!
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2 * scale + 1,
    );
    final points = _edgePoints(size, 1.5, 3);
    final n = points.length;
    // Two pulses going round, a bright head with a fading tail.
    for (var k = 0; k < 2; k++) {
      final head = (t * 2 + k / 2) * n;
      final tail = (n * .18).round();
      for (var j = 0; j < tail; j += 2) {
        final (p, _) = _along(points, head - j);
        final fade = 1 - j / tail;
        canvas.drawCircle(p, (2.6 * fade + .6) * scale + .6, Paint()..color = Color.lerp(mid, core, fade)!.withValues(alpha: fade));
      }
      final (p, _) = _along(points, head);
      canvas.drawCircle(p, 18 * scale, Paint()..shader = _softDisc(p, 9 * scale, mid.withValues(alpha: .9)));
    }
    // Streaks racing round just inside the edge.
    final random = Random(23);
    for (var i = 0; i < 9; i++) {
      final start = random.nextDouble(), depth = (6 + random.nextDouble() * 12) * scale;
      final speed = (1 + random.nextInt(3)) * (random.nextBool() ? 1 : -1);
      final at = (start + t * speed) % 1;
      final len = (.03 + random.nextDouble() * .04) * n;
      final streak = Path();
      for (var j = 0; j <= 6; j++) {
        final (p, inward) = _along(points, at * n - speed.sign * len * j / 6);
        final q = p + inward * depth;
        j == 0 ? streak.moveTo(q.dx, q.dy) : streak.lineTo(q.dx, q.dy);
      }
      canvas.drawPath(
        streak,
        Paint()
          ..color = mid.withValues(alpha: .75)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4 * scale + .4
          ..strokeCap = StrokeCap.round
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, 1 * scale + .3),
      );
    }
    // Specks flickering near the edge.
    for (var i = 0; i < 24; i++) {
      final (p, inward) = points[random.nextInt(n)];
      final phase = random.nextDouble();
      final at = p + inward * (4 + random.nextDouble() * 20) * scale;
      final alpha = .2 + .6 * (.5 + .5 * sin((t * 8 + phase) * 2 * pi));
      canvas.drawCircle(at, (.7 + random.nextDouble()) * scale + .3, Paint()..color = core.withValues(alpha: alpha));
    }
  }

  /// The blazing frame (goes with Blazing fire and the fire dragon): hard-edged anime flames all round the edge in
  /// flat colour bands (crimson outside, then orange, yellow and a white-hot core), tallest along the bottom, boiling
  /// with a warm glow and sparks flung off them.
  void _blazeEdge(Canvas canvas, Size size, List<Color> colors) {
    final scale = _scale(size);
    final t = turn;
    final edge = RRect.fromRectAndRadius((Offset.zero & size).deflate(1.5), Radius.circular(radius));
    _rimGlow(canvas, edge, colors[1 % colors.length].withValues(alpha: .45), 14 * scale + 4);
    final points = _edgePoints(size, 0, 11 * scale + 3);
    final roots = _flameRoots(points, size, scale, dark: false);
    // One path per colour band: each flame again, shorter and thinner, in the next colour.
    const bands = [1.0, .7, .45, .22];
    final layers = [for (final _ in bands) Path()];
    // Share one unit-radius gradient across the outward flames.
    final outerPaint = Paint()
      ..shader = RadialGradient(
        colors: [colors.last, colors[2], colors[1], colors.first.withValues(alpha: 0)],
        stops: const [0, .22, .52, 1],
      ).createShader(Rect.fromCircle(center: Offset.zero, radius: 1));
    for (var i = 0; i < points.length; i++) {
      final p = points[i].$1;
      final root = roots[i], phase = root.phase;
      final boil = .5 + .5 * sin(24 * pi * t + i);
      final length = root.length * (.75 + .25 * sin((t * 6 + phase) * 2 * pi) + boil * .3) * root.variation;
      final width = root.width;
      final sway = sin((t * 3 + phase) * 2 * pi) * .8 + (boil - .5) * .4;
      // Fade the outer flames from a hot base into the halo at the tip.
      if (i.isEven) {
        final reach = (8 + 9 * boil + 4 * sway) * scale;
        canvas.save();
        canvas.translate(p.dx, p.dy);
        canvas.scale(reach);
        final flame = Path();
        _addFlame(flame, Offset.zero, root.outer, 1, width * .7 / reach, sway);
        canvas.drawPath(flame, outerPaint);
        canvas.restore();
      }
      for (var k = 0; k < bands.length; k++) {
        final f = bands[k];
        _addFlame(layers[k], p, root.way, length * f, width * (.35 + .65 * f), sway);
      }
    }
    for (final (k, layer) in layers.indexed) {
      canvas.drawPath(layer, Paint()..color = colors[k % colors.length]);
    }
    // Sparks: small hard bits flung in and up.
    final sparks = Random(9);
    for (var i = 0; i < 12; i++) {
      final (p, inward) = points[sparks.nextInt(points.length)];
      final life = (t * 3 + sparks.nextDouble()) % 1;
      final at = p + (inward * (16 + sparks.nextDouble() * 26) + const Offset(0, -12)) * (scale * life);
      final s = ((1 + sparks.nextDouble() * 1.6) * scale + .4) * sin(life * pi);
      final spark = Path()
        ..moveTo(at.dx, at.dy - s * 1.6)
        ..lineTo(at.dx + s * .6, at.dy)
        ..lineTo(at.dx, at.dy + s * 1.6)
        ..lineTo(at.dx - s * .6, at.dy)
        ..close();
      canvas.drawPath(spark, Paint()..color = colors[2 % colors.length]);
    }
  }

  /// The lightning frame (goes with the lightning dragon): a pale blue edge, glowing, with jagged arcs jumping along
  /// it and forking into the card. A pulse every two seconds lights the whole
  /// edge up.
  void _crackleEdge(Canvas canvas, Size size, List<Color> colors) {
    final scale = _scale(size);
    final deep = colors.first, pale = colors[1 % colors.length], white = colors.last;
    final t = turn;
    final pulse = .5 + .5 * cos(t * 6 * pi);
    final edge = RRect.fromRectAndRadius((Offset.zero & size).deflate(1.5), Radius.circular(radius));
    _rimGlow(canvas, edge, deep.withValues(alpha: .45 + .35 * pulse), (9 + 5 * pulse) * scale + 3);
    canvas.drawRRect(
      edge,
      Paint()
        ..color = Color.lerp(pale, white, pulse)!
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5 * scale + .8,
    );
    final points = _edgePoints(size, 2, 5 * scale + 2);
    final n = points.length;
    final r = Random(97);
    final arcs = Path();
    const arcCount = 5;
    for (var a = 0; a < arcCount; a++) {
      final start = (a / arcCount + t) * n;
      final length = 5 + r.nextInt(12);
      for (var j = 0; j <= length; j++) {
        final (p, inward) = _along(points, start + j);
        final q = p + inward * ((r.nextDouble() * 14 - 6 + 3 * sin(j + 36 * pi * t)) * scale);
        j == 0 ? arcs.moveTo(q.dx, q.dy) : arcs.lineTo(q.dx, q.dy);
        // Now and then a fork reaching into the card.
        if (j > 0 && j < length && r.nextDouble() < .18) {
          var f = q;
          final fork = Path()..moveTo(f.dx, f.dy);
          final reach = 3 + r.nextInt(3);
          for (var k = 0; k < reach; k++) {
            f += inward * (5 + r.nextDouble() * 6) * scale + Offset(-inward.dy, inward.dx) * (r.nextDouble() - .5) * 10 * scale;
            fork.lineTo(f.dx, f.dy);
          }
          arcs.addPath(fork, Offset.zero);
          arcs.moveTo(q.dx, q.dy);
        }
      }
    }
    Paint stroke(Color c, double w) => Paint()
      ..color = c
      ..style = PaintingStyle.stroke
      ..strokeWidth = w
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;
    // A glow of widening faint strokes. A real blur follows the arcs all round the card on every frame, and cost
    // more than everything else on it.
    for (final (w, alpha) in const [(13.0, .1), (9.5, .15), (6.5, .22), (4.0, .3)]) {
      canvas.drawPath(arcs, stroke(deep.withValues(alpha: alpha), w * scale + 1.5));
    }
    canvas.drawPath(arcs, stroke(pale, 1.6 * scale + .6));
    canvas.drawPath(arcs, stroke(white, .7 * scale + .3));
  }

  /// The water frame (goes with the water dragon): two waves running round the edge in opposite directions, deep blue
  /// under teal, with curls of foam on the crests and bubbles rising off them.
  void _tideEdge(Canvas canvas, Size size, List<Color> colors) {
    final scale = _scale(size);
    final deep = colors.first, teal = colors[1 % colors.length], foam = colors.last;
    final t = turn;
    final edge = RRect.fromRectAndRadius((Offset.zero & size).deflate(1.5), Radius.circular(radius));
    _rimGlow(canvas, edge, teal.withValues(alpha: .35), 12 * scale + 3);
    final points = _edgePoints(size, 0, 3);
    final n = points.length;
    final perimeter = 2 * (size.width + size.height);
    // A whole number of waves round the card, so the loop joins up.
    final waves = max(6, (perimeter / (34 * scale + 10)).round());
    for (final (depth, amp, speed, color, width) in [
      (7.0, 3.5, 2, deep, 7.0),
      (4.0, 2.5, -3, teal, 3.5),
    ]) {
      final wave = Path();
      for (var i = 0; i <= n; i++) {
        final (p, inward) = points[i % n];
        final d = depth * scale + 1 + amp * scale * sin((i / n * waves - t * speed) * 2 * pi);
        final q = p + inward * d;
        i == 0 ? wave.moveTo(q.dx, q.dy) : wave.lineTo(q.dx, q.dy);
      }
      // The water between the wave and the edge, then the wave's top.
      canvas.drawPath(
        wave,
        Paint()
          ..color = color.withValues(alpha: .55)
          ..style = PaintingStyle.stroke
          ..strokeWidth = (depth + amp) * 2 * scale + 2,
      );
      canvas.drawPath(
        wave,
        Paint()
          ..color = Color.lerp(color, foam, .35)!
          ..style = PaintingStyle.stroke
          ..strokeWidth = width * .35 * scale + .8,
      );
    }
    // Foam curling on the teal wave's crests, and bubbles rising off them.
    final random = Random(19);
    for (var k = 0; k < waves; k++) {
      final at = ((k + .25 + t * -3) / waves) % 1;
      final (p, inward) = _along(points, at * n);
      final c = p + inward * (6.5 * scale + 1);
      canvas.drawArc(
        Rect.fromCircle(center: c, radius: 2.6 * scale + .8),
        atan2(inward.dy, inward.dx) + pi * .2,
        pi * 1.2,
        false,
        Paint()
          ..color = foam.withValues(alpha: .9)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2 * scale + .4
          ..strokeCap = StrokeCap.round,
      );
      final phase = random.nextDouble();
      final life = (t * 3 + phase) % 1;
      final b = c + inward * life * 20 * scale + Offset(sin((life + phase) * 4 * pi) * 2 * scale, -life * 8 * scale);
      canvas.drawCircle(
        b,
        (1 + random.nextDouble() * 1.4) * scale + .4,
        Paint()
          ..color = foam.withValues(alpha: .7 * (1 - life))
          ..style = PaintingStyle.stroke
          ..strokeWidth = .8 * scale + .3,
      );
    }
  }

  /// The ink frame (goes with the hand-drawn smoke): a cream line outlined in ink, drawn again a little differently
  /// with a continuous wobble, a sketchy second line inside it, and doodled
  /// sparkles at two corners.
  void _inkEdge(Canvas canvas, Size size, List<Color> colors) {
    final scale = _scale(size);
    final paper = colors.first, ink = colors.last;
    final points = _edgePoints(size, 4 * scale + 2, 14 * scale + 6);
    final n = points.length;
    Path line(int seed, double inset, double wobble) {
      final r = Random(seed);
      final pts = [
        for (final (p, inward) in points) p + inward * (inset + sin(2 * pi * (turn * 4 + r.nextDouble())) * wobble),
      ];
      // Smooth through the points: from midpoint to midpoint, each point a control point.
      final path = Path();
      Offset mid(int i) => (pts[i % n] + pts[(i + 1) % n]) / 2;
      path.moveTo(mid(0).dx, mid(0).dy);
      for (var i = 1; i <= n; i++) {
        final c = pts[i % n], m = mid(i);
        path.quadraticBezierTo(c.dx, c.dy, m.dx, m.dy);
      }
      return path..close();
    }

    final main = line(1, 0, 1.3 * scale + .3);
    canvas.drawPath(
      main,
      Paint()
        ..color = ink.withValues(alpha: .9)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4.5 * scale + 1.5
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.drawPath(
      main,
      Paint()
        ..color = paper
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2 * scale + .8
        ..strokeJoin = StrokeJoin.round,
    );
    // The sketchy line inside: only some of it, broken where the pen lifted.
    final sketch = line(5, 5 * scale + 1.5, 1.8 * scale + .3);
    final pen = Paint()
      ..color = paper.withValues(alpha: .7)
      ..style = PaintingStyle.stroke
      ..strokeWidth = .9 * scale + .4
      ..strokeCap = StrokeCap.round;
    final gaps = Random(2);
    for (final metric in sketch.computeMetrics()) {
      var at = 0.0;
      while (at < metric.length) {
        final dash = (30 + gaps.nextDouble() * 60) * scale + 8;
        canvas.drawPath(metric.extractPath(at, at + dash), pen);
        at += dash + (6 + gaps.nextDouble() * 18) * scale + 2;
      }
    }
    // Doodled sparkles at the top left and bottom right, outlined in ink.
    for (final (i, corner) in [Offset(size.width * 0, 0), Offset(size.width, size.height)].indexed) {
      final r = Random(i);
      final inward = Offset(corner.dx == 0 ? 1 : -1, corner.dy == 0 ? 1 : -1);
      final c = corner + inward * (radius * .55 + 10 * scale + 3) + Offset(r.nextDouble() - .5, r.nextDouble() - .5) * 1.5 * scale;
      final big = (7 + sin(turn * 8 * pi + i) * 1.5) * scale + 2, small = big * .3;
      final star = Path();
      for (var k = 0; k < 8; k++) {
        final a = k * pi / 4 + (r.nextDouble() - .5) * .15;
        final d = k.isEven ? big : small;
        final pt = c + Offset(cos(a), sin(a)) * d;
        k == 0 ? star.moveTo(pt.dx, pt.dy) : star.lineTo(pt.dx, pt.dy);
      }
      star.close();
      canvas.drawPath(
        star,
        Paint()
          ..color = ink.withValues(alpha: .9)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.6 * scale + 1
          ..strokeJoin = StrokeJoin.round,
      );
      canvas.drawPath(star, Paint()..color = paper);
    }
  }

  /// The Pixel frame: two rows of blocks along the card's edge, stepping round its corners, with lights running
  /// round it like a marquee. Cache the blocks in draw order, including their light index. Only the six colours
  /// change each tick. A negative index marks the fixed inner rim.
  static final _pixelRims = <(Size, double), List<(Rect, int)>>{};

  List<(Rect, int)> _pixelBlocks(Size size) {
    final key = (size, radius);
    final cached = _pixelRims[key];
    if (cached != null) return cached;
    final blocks = <(Rect, int)>[];
    final p = max(2.0, (4 * _scale(size)).roundToDouble());
    final bounds = Offset.zero & size;
    final rrect = RRect.fromRectAndRadius(bounds, Radius.circular(radius));
    bool inside(double x, double y) {
      final center = Offset(x + p / 2, y + p / 2);
      if (!bounds.contains(center)) return false;
      // Only a corner needs the rounded-rectangle test, even on the first frame.
      if (center.dx >= radius && center.dx < size.width - radius) return true;
      if (center.dy >= radius && center.dy < size.height - radius) return true;
      return rrect.contains(center);
    }
    final band = radius + 3 * p;
    final cols = (size.width / p).ceil(), rows = (size.height / p).ceil();
    for (var gy = 0; gy < rows; gy++) {
      final y = gy * p;
      final nearTopOrBottom = y < band || y > size.height - band;
      for (var gx = 0; gx < cols; gx++) {
        final x = gx * p;
        if (!nearTopOrBottom && x > band && x < size.width - band) {
          gx = ((size.width - band) / p).floor(); // skip the middle of the row
          continue;
        }
        if (!inside(x, y)) continue;
        bool edge(double step) =>
            !inside(x - step, y) || !inside(x + step, y) || !inside(x, y - step) || !inside(x, y + step);
        final outer = edge(p);
        if (outer || edge(2 * p)) blocks.add((Rect.fromLTWH(x, y, p, p), outer ? (gx + gy) % 6 : -1));
      }
    }
    if (_pixelRims.length >= 8) _pixelRims.remove(_pixelRims.keys.first);
    return _pixelRims[key] = blocks;
  }

  void _pixelFrame(Canvas canvas, Size size, List<Color> colors) {
    Paint block(Color color) => Paint()
      ..isAntiAlias = false
      ..color = color;
    final inner = block(colors[1 % colors.length].withValues(alpha: .85));
    final lights = [
      for (var i = 0; i < 6; i++)
        block(Color.lerp(colors.first, colors.last, max(0.0, 1 - ((i - turn * 24 + 3) % 6 - 3).abs()))!),
    ];
    for (final (rect, light) in _pixelBlocks(size)) {
      canvas.drawRect(rect, light < 0 ? inner : lights[light]);
    }
  }

  /// Bullets shot across the card in bursts from either side: a flash at the muzzle, a tracer streaking across, a
  /// brass casing flying out, and where one hits, a hole with cracks round it that fades after a while.
  void _bullets(Canvas canvas, Size size) {
    final scale = _scale(size);
    const loop = 6.0;
    const shots = [.04, .07, .10, .36, .39, .60, .63, .66, .86];
    const left = [true, true, true, false, false, true, true, true, false];
    final reach = size.width + 80 * scale;
    final speed = reach / .22; // across the card in about a fifth of a second
    const brass = Color(0xFFD9A441);
    for (var k = 0; k < shots.length; k++) {
      final random = Random(k * 13 + 1);
      final y = size.height * (.15 + random.nextDouble() * .75);
      final hits = random.nextDouble() < .55;
      final distance = hits ? size.width * (.3 + random.nextDouble() * .6) : reach;
      final t = ((time - shots[k]) % 1) * loop; // seconds since this shot
      final dir = left[k] ? 1.0 : -1.0;
      final edge = left[k] ? 0.0 : size.width;
      double xAt(double d) => edge + dir * d;
      final flight = distance / speed;
      // The hole.
      if (hits && t >= flight) {
        final age = t - flight;
        final alpha = age < 2.5 ? 1.0 : (1 - (age - 2.5)).clamp(0.0, 1.0);
        if (alpha > 0) {
          final hole = Offset(xAt(distance), y);
          _halo(canvas, hole, 5 * scale, Colors.black.withValues(alpha: .35 * alpha));
          final crack = Paint()
            ..color = Colors.white.withValues(alpha: .35 * alpha)
            ..strokeWidth = .8 * scale
            ..strokeCap = StrokeCap.round;
          final cracks = Random(k * 7 + 2);
          for (var i = 0; i < 6; i++) {
            final a = (i + cracks.nextDouble() * .7) * 2 * pi / 6;
            final len = (5 + cracks.nextDouble() * 7) * scale;
            final d = Offset(cos(a), sin(a));
            canvas.drawLine(hole + d * 2.6 * scale, hole + d * len, crack);
          }
          canvas.drawCircle(hole, 2.4 * scale, Paint()..color = const Color(0xFF0A0A0A).withValues(alpha: .9 * alpha));
          canvas.drawCircle(
            hole,
            2.4 * scale,
            Paint()
              ..color = const Color(0xFF9A9AA2).withValues(alpha: .6 * alpha)
              ..style = PaintingStyle.stroke
              ..strokeWidth = .8 * scale,
          );
        }
      }
      // The tracer.
      if (t < flight) {
        final head = Offset(xAt(t * speed), y);
        final tail = Offset(xAt(max(0.0, t * speed - 70 * scale)), y);
        final streak = Rect.fromPoints(tail, head).inflate(2 * scale);
        canvas.drawLine(
          tail,
          head,
          Paint()
            ..color = const Color(0xFFFF9A2E).withValues(alpha: .45)
            ..strokeWidth = 4 * scale
            ..maskFilter = MaskFilter.blur(BlurStyle.normal, 3 * scale),
        );
        canvas.drawLine(
          tail,
          head,
          Paint()
            ..shader = LinearGradient(
              begin: left[k] ? Alignment.centerLeft : Alignment.centerRight,
              end: left[k] ? Alignment.centerRight : Alignment.centerLeft,
              colors: const [Color(0x00FFE9A8), Color(0xFFFFF4D6)],
            ).createShader(streak)
            ..strokeWidth = 1.6 * scale
            ..strokeCap = StrokeCap.round,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(Rect.fromCenter(center: head, width: 6 * scale, height: 2.4 * scale), Radius.circular(1.2 * scale)),
          Paint()..color = brass,
        );
      }
      // The muzzle flash.
      if (t < .08) {
        final alpha = 1 - t / .08;
        final muzzle = Offset(edge, y);
        _halo(canvas, muzzle, 14 * scale, const Color(0xFFFF8A1A).withValues(alpha: .6 * alpha));
        final flash = Path();
        for (var i = 0; i < 5; i++) {
          final a = (i - 2) * .45;
          final len = (i == 2 ? 18 : 10) * scale;
          final tip = muzzle + Offset(dir * cos(a), sin(a)) * len;
          final side = Offset(-sin(a), cos(a)) * 2.2 * scale;
          flash
            ..moveTo(muzzle.dx + side.dx, muzzle.dy + side.dy)
            ..lineTo(tip.dx, tip.dy)
            ..lineTo(muzzle.dx - side.dx, muzzle.dy - side.dy)
            ..close();
        }
        canvas.drawPath(flash, Paint()..color = const Color(0xFFFFE08A).withValues(alpha: alpha));
        canvas.drawCircle(muzzle, 3.5 * scale, Paint()..color = Colors.white.withValues(alpha: alpha));
      }
      // The casing, thrown up and in, falling and tumbling.
      if (t < .9) {
        final at = Offset(
          edge + dir * (8 * scale + t * 45 * scale),
          y - 70 * scale * t + 190 * scale * t * t,
        );
        canvas.save();
        canvas.translate(at.dx, at.dy);
        canvas.rotate(dir * t * 22);
        canvas.drawRRect(
          RRect.fromRectAndRadius(Rect.fromCenter(center: Offset.zero, width: 2.4 * scale, height: 6 * scale), Radius.circular(.8 * scale)),
          Paint()..color = brass.withValues(alpha: t < .7 ? 1 : (.9 - t) / .2),
        );
        canvas.restore();
      }
    }
  }

  /// A string of coloured bulbs hanging along the top, twinkling.
  void _lights(Canvas canvas, Size size) {
    final scale = (size.width / 360).clamp(.3, 1.4).toDouble();
    final gap = 30 * scale;
    final count = (size.width / gap).floor() + 1;
    final sag = 7 * scale, top = 6 * scale;
    double wireY(double x) => top + sin((x / gap) * pi).abs() * sag;
    final wire = Path()..moveTo(0, wireY(0));
    for (var x = 2.0; x <= size.width; x += 2) {
      wire.lineTo(x, wireY(x));
    }
    canvas.drawPath(
      wire,
      Paint()
        ..color = const Color(0xFF1C2B1C)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4 * scale,
    );
    for (var i = 0; i < count; i++) {
      final x = (i + .5) * gap;
      if (x > size.width) break;
      final at = Offset(x, wireY(x) + 5 * scale);
      final color = _bulbs[i % _bulbs.length];
      final bright = .55 + .45 * (.5 + .5 * sin((time * 3 + i * .37) * 2 * pi));
      _halo(canvas, at, 9 * scale, color.withValues(alpha: .45 * bright));
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromCenter(center: at, width: 5.5 * scale, height: 8 * scale), Radius.circular(3 * scale)),
        Paint()..color = Color.lerp(color.withValues(alpha: 1), Colors.white, .25 * bright)!.withValues(alpha: .6 + .4 * bright),
      );
    }
  }

  @override
  bool shouldRepaint(_Frame old) =>
      old.margin != margin ||
      old.radius != radius ||
      old.tint != tint ||
      old.turn != turn ||
      old.time != time ||
      old.roll != roll ||
      old.face != face ||
      old.seed != seed ||
      old.colors != colors ||
      old.edge != edge ||
      old.glow != glow ||
      old.decor != decor ||
      old.layer != layer || old.banner != banner;
}

/// A kept picture of a glow (see [_Frame._glowPicture]) laid round a card: its corners as they are, its middle
/// stretched along the sides, all cut into small steps so a gradient can turn round the card by giving each point its
/// colour.
class _GlowMesh {
  /// [area] is where the glow is on the card, [pixels] how large the picture is each way, [ratio] of them to a unit.
  _GlowMesh(Rect area, int pixels, double ratio) {
    // The two pixels in the middle are the same as those beside them, and so can be stretched.
    final corner = pixels ~/ 2 - 1;
    // Where the steps are across (or down) the card, and which pixel of the picture is there. Without a graphics card,
    // a point right in the middle of a pixel can light it twice. A card is on a whole pixel or an even part of one, so
    // the points are put at .4.
    List<(double, double)> steps(double from, double to) {
      final start = from * ratio, end = to * ratio, middle = end - start - corner * 2;
      final n = (corner / ratio / _step).ceil(), m = (middle / ratio / _step).ceil();
      double off(double at) => at.floor() + .4;
      return [
        (from, 0),
        for (var i = 1; i <= n; i++)
          if (off(start + corner * i / n) case final at) (at / ratio, at - start),
        for (var i = 1; i < m; i++) (off(start + corner + middle * i / m) / ratio, pixels / 2),
        for (var i = n; i > 0; i--)
          if (off(end - corner * i / n) case final at) (at / ratio, pixels - (end - at)),
        (to, pixels.toDouble()),
      ];
    }

    final across = steps(area.left, area.right), down = steps(area.top, area.bottom);
    final points = <double>[], picture = <double>[], corners = <int>[];
    final at = <(int, int), int>{};
    int point(int x, int y) => at.putIfAbsent((x, y), () {
      points.addAll([across[x].$1, down[y].$1]);
      picture.addAll([across[x].$2, down[y].$2]);
      return points.length ~/ 2 - 1;
    });
    final inside = area.deflate(corner / ratio);
    for (var x = 1; x < across.length; x++) {
      for (var y = 1; y < down.length; y++) {
        // Nothing glows in the middle of the card.
        if (inside.contains(Offset((across[x - 1].$1 + across[x].$1) / 2, (down[y - 1].$1 + down[y].$1) / 2))) continue;
        final a = point(x - 1, y - 1), b = point(x, y - 1), c = point(x - 1, y), d = point(x, y);
        corners.addAll([a, b, c, b, d, c]);
      }
    }
    _points = Float32List.fromList(points);
    _picture = Float32List.fromList(picture);
    _corners = Uint16List.fromList(corners);
    final center = area.center;
    _around = Float32List.fromList([
      for (var i = 0; i < points.length; i += 2) atan2(points[i + 1] - center.dy, points[i] - center.dx) / (2 * pi),
    ]);
    _tints = Int32List(_around.length);
  }

  static const _step = 16.0;
  late final Float32List _points, _picture;

  /// How far round the card each point is, as a share of the whole way.
  late final Float32List _around;
  late final Uint16List _corners;
  late final Int32List _tints;

  // A gradient's colours all the way round, in small steps.
  static const _shades = 1024;
  static final _tables = Expando<Int32List>();
  static Int32List _table(List<Color> colors) => _tables[colors] ??= Int32List.fromList([
    for (var i = 0; i < _shades; i++)
      if (i * (colors.length - 1) / _shades case final at)
        Color.lerp(colors[at.floor()], colors[at.floor() + 1], at - at.floor())!.toARGB32(),
  ]);

  void draw(Canvas canvas, Shader picture, List<Color> colors, double turn) {
    final table = _table(colors);
    for (var i = 0; i < _tints.length; i++) {
      _tints[i] = table[((_around[i] - turn) * _shades).round() & (_shades - 1)];
    }
    final vertices = Vertices.raw(
      VertexMode.triangles,
      _points,
      textureCoordinates: _picture,
      colors: _tints,
      indices: _corners,
    );
    canvas.drawVertices(vertices, BlendMode.modulate, Paint()..shader = picture);
    vertices.dispose();
  }
}

/// [cards], each [tile] wide, side by side in rows as in a [Wrap] that is [width] wide, but with each row by itself:
/// the children of a list, which only makes the ones on screen and a little past it. There can be hundreds of cards.
/// [runSpacing] is under every row, the last one too: rows of one height let the list know how long it is. [centred]:
/// the rows together are in the middle, each still starting under the one above.
List<Widget> cardRows(
  List<Widget> cards, {
  required double width,
  required double tile,
  required double spacing,
  required double runSpacing,
  bool centred = false,
}) {
  final across = max(1, (width + spacing) ~/ (tile + spacing));
  final used = min(across, cards.length) * (tile + spacing) - spacing;
  return [
    for (var at = 0; at < cards.length; at += across)
      Padding(
        padding: EdgeInsetsDirectional.only(start: centred ? max(0, (width - used) / 2) : 0, bottom: runSpacing),
        child: Wrap(spacing: spacing, children: cards.sublist(at, min(at + across, cards.length))),
      ),
  ];
}

/// A sample that doesn't move, drawn directly every time (see [_Layers.directly]).
class _StillFrame extends _Frame {
  _StillFrame(
    super.colors,
    super.turn, {
    required super.glow,
    super.edge,
    required super.radius,
    super.decor,
    super.tint,
    super.time,
    super.face,
  }) : super(layer: _Layer.both, repaint: decor.isScene ? _Paintings.changes : null);

  @override
  void paint(Canvas canvas, Size size) => _Layers.directly(() => super.paint(canvas, size));
}

/// Something drawn with the paintings that isn't a card or a banner itself: they stay while it's there, and go after it.
class _KeepsPaintings extends StatefulWidget {
  const _KeepsPaintings({required this.child});
  final Widget child;
  @override
  State<_KeepsPaintings> createState() => _KeepsPaintingsState();
}

class _KeepsPaintingsState extends State<_KeepsPaintings> {
  @override
  void initState() {
    super.initState();
    _Paintings.hold();
  }

  @override
  void dispose() {
    _Paintings.release();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// A small sample of a style, to pick it by.
class CardStyleSample extends StatelessWidget {
  const CardStyleSample({
    super.key,
    required this.style,
    required this.banner,
    required this.selected,
    required this.onTap,
    this.label,
    this.still = false,
    this.keepScene = false,
  });
  final bool still;
  final bool keepScene;
  final CardStyle style;

  /// Shown under it instead of the style's name.
  final String? label;
  final Color banner;
  final bool selected;
  final VoidCallback onTap;

  // One representative frame. Paint over the mock banner in a single pass.
  Widget _still() {
    final colors = style.background(banner);
    final phase = switch (style.decor) {
      CardDecor.dragon => .43,
      _ => .12,
    };
    final sample = RepaintBoundary(
      child: CustomPaint(
        foregroundPainter: _StillFrame(
          style.frame,
          style.turning ? phase : 0,
          glow: style.glow,
          edge: style.edge,
          radius: 10,
          decor: style.decor,
          tint: style.tint,
          time: phase,
          face: 5,
        ),
        child: Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            color: colors == null ? panelColor : null,
            gradient: colors == null ? null : LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: colors),
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              Positioned(top: 0, left: 0, right: 0, height: 19, child: ColoredBox(color: banner)),
              Positioned(
                left: 9,
                top: 12,
                child: CircleAvatar(
                  radius: 8,
                  backgroundColor: style.top(banner),
                  child: const CircleAvatar(radius: 6, backgroundColor: Colors.white54),
                ),
              ),
              for (final (y, width) in const [(33.0, 44.0), (43.0, 27.0)])
                Positioned(
                  left: 10,
                  top: y,
                  width: width,
                  height: 4,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(2),
                      color: style.light(banner) ? Colors.black26 : Colors.white30,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    return style.decor.isScene ? _KeepsPaintings(child: sample) : sample;
  }

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: selected,
    label: '${label ?? style.name} card style',
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: SizedBox(
        width: 92,
        child: Column(
          children: [
            Container(
              height: 64,
              // Leave space for the outer glow within each tile so it stays clear of neighbouring options.
              padding: const EdgeInsets.all(5),
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: selected ? accent : Colors.white12, width: selected ? 2.5 : 1),
              ),
              child: still
                  ? Stack(
                      fit: StackFit.expand,
                      children: [
                        _still(),
                        if (selected)
                          Positioned(
                            right: 6,
                            bottom: 6,
                            child: CircleAvatar(
                              radius: 9,
                              backgroundColor: accent,
                              child: const Icon(Icons.check, size: 14, color: Colors.white),
                            ),
                          ),
                      ],
                    )
                  : StyledCard(
                      style: style,
                      banner: banner,
                      radius: 10,
                      blur: false,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          CardEffectOver(keepScene: keepScene, child: Container(height: 18, color: banner)),
                          const SizedBox(height: 5),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            child: Container(
                              height: 8,
                              decoration: BoxDecoration(color: style.box(banner), borderRadius: BorderRadius.circular(4)),
                            ),
                          ),
                          if (selected)
                            Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Icon(Icons.check, size: 14, color: accent),
                            ),
                        ],
                      ),
                    ),
            ),
            const SizedBox(height: 4),
            // Reserve one line so the buttons below the samples stay aligned.
            SizedBox(
              height: MediaQuery.textScalerOf(context).scale(12) * 1.5,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  label ?? style.name,
                  maxLines: 1,
                  softWrap: false,
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
