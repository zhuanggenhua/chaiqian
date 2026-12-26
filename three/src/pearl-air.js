// The ground-level mist is much denser than rain above the quays. Integrate
// an exponential aerosol profile along the eye ray (210 m scale height) and
// use Beer-Lambert attenuation beyond the original near-field fog.
export function pearlAir(shader){
  shader.fragmentShader=shader.fragmentShader.replace('#include <fog_fragment>',`
    #ifdef USE_FOG
      #ifdef FOG_EXP2
        float eyeY=max(0.,cameraPosition.y);
        float targetY=max(0.,cameraPosition.y-(vViewPosition*mat3(viewMatrix)).y);
        float dy=abs(targetY-eyeY)/210.;
        float average=exp(-min(eyeY,targetY)/210.)*(dy<.001?1.:(1.-exp(-dy))/dy);
        float rangeM=length(vViewPosition);
        float rainPath=fogDensity*rangeM*(.23+.42*average);
        float localPath=fogDensity*vFogDepth;
        float opticalDepth=mix(localPath*localPath,rainPath,smoothstep(110.,370.,rangeM));
        gl_FragColor.rgb=mix(fogColor,gl_FragColor.rgb,exp(-opticalDepth));
      #else
        gl_FragColor.rgb=mix(gl_FragColor.rgb,fogColor,smoothstep(fogNear,fogFar,vFogDepth));
      #endif
    #endif`)
}

