class_name SwfAnimationTag extends Resource;
## 表示一个SWF标签

enum SWF_TAG {
	End = 0,
	ShowFrame = 1,
	DefineShape = 2,
	FreeCharacter = 3,
	PlaceObject = 4,
	RemoveObject = 5,
	DefineBits = 6,
	DefineButton = 7,
	JPEGTables = 8,
	SetBackgroundColor = 9,
	DefineFont = 10,
	DefineText = 11,
	DoAction = 12,
	DefineFontInfo = 13,
	DefineSound = 14,
	StartSound = 15,
	DefineButtonSound = 17,
	SoundStreamHead = 18,
	SoundStreamBlock = 19,
	DefineBitsLossless = 20,
	DefineBitsJPEG2 = 21,
	DefineShape2 = 22,
	DefineButtonCxform = 23,
	Protect = 24,
	PlaceObject2 = 26,
	RemoveObject2 = 28,
	DefineShape3 = 32,
	DefineText2 = 33,
	DefineButton2 = 34,
	DefineBitsJPEG3 = 35,
	DefineBitsLossless2 = 36,
	DefineEditText = 37,
	DefineSprite = 39,
	ProductInfo = 41,
	FrameLabel = 43,
	SoundStreamHead2 = 45,
	DefineMorphShape = 46,
	DefineFont2 = 48,
	ExportAssets = 56,
	ImportAssets = 57,
	EnableDebugger = 58,
	DoInitAction = 59,
	DefineVideoStream = 60,
	VideoFrame = 61,
	DefineFontInfo2 = 62,
	EnableDebugger2 = 64,
	ScriptLimits = 65,
	SetTabIndex = 66,
	FileAttributes = 69,
	PlaceObject3 = 70,
	ImportAssets2 = 71,
	DefineFontAlignZones = 73,
	CSMTextSettings = 74,
	DefineFont3 = 75,
	SymbolClass = 76,
	Metadata = 77,
	DefineScalingGrid = 78,
	DoABC = 82,
	DefineShape4 = 83,
	DefineMorphShape2 = 84,
	DefineSceneAndFrameLabelData = 86,
	DefineBinaryData = 87,
	DefineFontName = 88,
	StartSound2 = 89,
	DefineBitsJPEG4 = 90,
	DefineFont4 = 91,
	EnableTelemetry = 93
};

enum PlaceObjectAction {
	PlaceFlagHasMove              = 0b00000001,  # 位0
	PlaceFlagHasIdRef             = 0b00000010,  # 位1
	PlaceFlagHasMatrix            = 0b00000100,  # 位2
	PlaceFlagHasColorTransform    = 0b00001000,  # 位3
	PlaceFlagHasMorphPosition     = 0b00010000,  # 位4（已废弃）
	PlaceFlagHasName              = 0b00100000,  # 位5
	PlaceFlagHasClippingDepth     = 0b01000000,  # 位6
	PlaceFlagHasActions           = 0b10000000,  # 位7（SWF 5+）
	
	PlaceFlagHasFilterList        = 0b00000001 << 8,  # 位8
	PlaceFlagHasBlendMode         = 0b00000010 << 8,  # 位9
	PlaceFlagHasCacheAsBitmap     = 0b00000100 << 8   # 位10
};

@export var type: SWF_TAG = SWF_TAG.End;
var length : int = 0;
var data : PackedByteArray = [];
