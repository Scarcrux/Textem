// Built on the host for the Sequoia guest, where only synthetic messages are on
// screen. Every run keeps <evidence>.png (the picture judged) and <evidence>.txt
// (each line read, with its box), so a verdict can be checked afterwards.
//   preview <picture.png | overview> <evidence>    ("overview" reads stdin)
#import <Cocoa/Cocoa.h>
#import <Vision/Vision.h>

int main(int argc, const char **argv) {
    @autoreleasepool {
        if (argc != 3) return 70;
        NSString *evidence = [NSString stringWithUTF8String:argv[2]];
        BOOL desktop = !strcmp(argv[1], "overview");
        NSData *data = desktop ? NSFileHandle.fileHandleWithStandardInput.readDataToEndOfFile :
            [NSData dataWithContentsOfFile:[NSString stringWithUTF8String:argv[1]]];
        if (!data.length) return 70;
        // Kept before reading it, so a Vision failure still leaves the picture.
        if (![data writeToFile:[evidence stringByAppendingPathExtension:@"png"] atomically:YES]) return 70;
        VNImageRequestHandler *handler = [[VNImageRequestHandler alloc] initWithData:data options:@{}];
        VNRecognizeTextRequest *request = [VNRecognizeTextRequest new];
        NSError *error = nil;
        if (![handler performRequests:@[request] error:&error]) {
            fprintf(stderr, "preview: Vision error %s %ld\n", error.domain.UTF8String, (long)error.code);
            return 70;
        }
        NSMutableString *read = [NSMutableString string];
        for (VNRecognizedTextObservation *line in request.results) {
            CGRect box = line.boundingBox;   // fractions of the picture, origin bottom left
            [read appendFormat:@"x=%.3f y=%.3f w=%.3f h=%.3f %@\n", box.origin.x, box.origin.y,
                box.size.width, box.size.height, [line topCandidates:1].firstObject.string];
        }
        if (![read writeToFile:[evidence stringByAppendingPathExtension:@"txt"]
                    atomically:YES encoding:NSUTF8StringEncoding error:NULL]) return 70;
        BOOL cover = NO, canary = NO, spaces = NO;
        for (VNRecognizedTextObservation *line in request.results) {
            NSString *text = [line topCandidates:1].firstObject.string.lowercaseString;
            if ([text containsString:@"pineapple"]) canary = YES;
            if (line.boundingBox.origin.y > 0.70 && [text hasPrefix:@"desktop"]) spaces = YES;
            if ([text containsString:@"textem is locked"]) cover = YES;
        }
        if (desktop && !spaces) {
            fprintf(stderr, "preview: missing Mission Control Desktop label in Spaces bar\n");
            return 70;
        }
        if (canary) return 1;
        if (!cover) fprintf(stderr, "preview: neither marker detected in %lu lines\n",
                            (unsigned long)request.results.count);
        return cover ? 0 : 70;
    }
}
