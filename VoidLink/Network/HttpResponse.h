//
//  HttpResponse.h
//  Moonlight
//
//  Created by Diego Waxemberg on 1/30/15.
//  Copyright (c) 2015 Moonlight Stream. All rights reserved.
//

static NSString* TAG_STATUS_CODE = @"status_code";
static NSString* TAG_STATUS_MESSAGE = @"status_message";

@protocol Response <NSObject>

- (void) populateWithData:(NSData*)data NS_SWIFT_NAME(populate(with:));

@property (nonatomic) NSInteger statusCode;
@property (nonatomic) NSString* statusMessage;
@property (nonatomic) NSData* data;

@end

@interface HttpResponse : NSObject <Response>

// The original XML value for callers that need an exact protocol status.
@property (nonatomic, readonly, copy, nullable) NSString *xmlStatusCode;

- (void) populateWithData:(NSData*)data NS_SWIFT_NAME(populate(with:));
- (void) parseData;
- (NSString*) getStringTag:(NSString*)tag NS_SWIFT_NAME(getStringTag(_:));
- (BOOL) getIntTag:(NSString *)tag value:(NSInteger*)value;
- (BOOL) isStatusOk;

@end
