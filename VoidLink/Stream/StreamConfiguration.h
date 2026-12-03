//
//  StreamConfiguration.h
//  Moonlight
//
//  Created by Diego Waxemberg on 10/20/14.
//  Copyright (c) 2014 Moonlight Stream. All rights reserved.
//
//  Modified by True砖家 since 2024.8.10
//  Copyright © 2024 True砖家 @ Bilibili. All rights reserved.
//

@class USBStreamVideoChannel;

@interface StreamConfiguration : NSObject

@property NSString* host;
@property NSInteger targetDisplay;
@property NSInteger displayStrategy;
@property (copy) NSString *physicalDisplayID;
@property (copy) NSString *hostUUID;
@property (copy) NSString *diagnosticSessionID;
@property BOOL usesUSBStreamTunnel;
@property (copy) NSString *easyTierEndpoint;
@property (copy) NSString *usbTunnelSessionID;
@property (strong) USBStreamVideoChannel *directUSBVideoChannel;
@property unsigned short httpsPort;
@property NSString* appVersion;
@property NSString* gfeVersion;
@property NSString* appID;
@property NSString* appName;
@property NSString* rtspSessionUrl;
@property int serverCodecModeSupport;
@property BOOL enableYUV444;
@property BOOL enablePIP;
@property BOOL fullColorRange;
@property BOOL enableHdr;
@property BOOL sdrPerformanceWorkaround;
@property int width;
@property int height;
@property int frameRate;
@property int frameRateX100;
@property int bitRate;
@property int riKeyId;
@property NSData* riKey;
@property int gamepadMask;
@property BOOL optimizeGameSettings;
@property BOOL playAudioOnPC;
@property BOOL redirectMic;
@property BOOL swapABXYButtons;
@property BOOL buttonVisualFeedback;
@property BOOL asyncNativeTouchPriority;
@property int gyroMode;
@property int emulatedControllerType;
@property int hapticEngine;
@property int audioConfiguration;
@property int supportedVideoFormats;
@property BOOL multiController;
@property NSData* serverCert;
@property int localMousePointerMode;
@property CGFloat localVolume;

@end
